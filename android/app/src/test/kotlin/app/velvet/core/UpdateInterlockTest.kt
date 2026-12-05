package app.velvet.core

import app.velvet.testing.FakeDeviceAdapter
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateInterlockTest {
    private val scheduler = ManualScheduler()
    private val adapter = FakeDeviceAdapter()
    private val runtime = SessionRuntime(scheduler, { "s" }).apply {
        attachAdapter(adapter)
        onPhoneBattery(80)
    }
    private val interlock = UpdateInterlock()
    private val spec = PatternSpec(IntensityStyle.HIGH, Waveform.STEADY, PatternFlow.WAVE, SessionMode.ADAPTIVE, 1.0, 7)
    private val limits = SessionLimits(SafetyController.ABSOLUTE_MAX_SESSION_MS, 0.6, null, null)
    private fun active() = runtime.snapshot().phase == SessionPhase.ACTIVE || runtime.snapshot().phase == SessionPhase.STOPPING

    private fun start() = interlock.startSession { runtime.start(StartRequest("Test", spec, limits)) }

    @Test fun `sessions cannot start while an update is in progress`() {
        assertTrue(interlock.tryBeginUpdate(::active))
        val result = start()
        assertEquals(StartResult.Refused(StartRefusal.UPDATE_IN_PROGRESS), result)
        assertTrue("no device output", adapter.acceptedSteps.isEmpty())
        interlock.endUpdate()
        assertTrue(start() is StartResult.Started)
    }

    @Test fun `an update cannot begin during a session or while it is stopping`() {
        assertTrue(start() is StartResult.Started)
        assertFalse(interlock.tryBeginUpdate(::active))
        assertFalse(interlock.updateInProgress)
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(10_000)
        assertFalse(active())
        assertTrue(interlock.tryBeginUpdate(::active))
    }

    @Test fun `the updater never changes session state or safety`() {
        assertTrue(start() is StartResult.Started)
        val before = runtime.snapshot()
        interlock.tryBeginUpdate(::active)
        interlock.endUpdate()
        val after = runtime.snapshot()
        assertEquals(before.phase, after.phase)
        assertEquals(before.effectiveLimitMs, after.effectiveLimitMs)
        assertEquals(before.sessionId, after.sessionId)
    }
}
