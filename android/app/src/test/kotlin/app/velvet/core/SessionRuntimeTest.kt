package app.velvet.core

import app.velvet.testing.FakeDeviceAdapter
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class SessionRuntimeTest {
    private lateinit var scheduler: ManualScheduler
    private lateinit var adapter: FakeDeviceAdapter
    private lateinit var runtime: SessionRuntime
    private val finished = mutableListOf<SessionRecord>()
    private val snapshots = mutableListOf<SessionSnapshot>()
    private var breakReminders = 0
    private var idCounter = 0

    private val spec = PatternSpec(IntensityStyle.HIGH, Waveform.STEADY, PatternFlow.WAVE, SessionMode.ADAPTIVE, 1.0, 7)
    private val limits = SessionLimits(SafetyController.ABSOLUTE_MAX_SESSION_MS, 0.6, null, null)

    @Before
    fun setUp() {
        scheduler = ManualScheduler()
        adapter = FakeDeviceAdapter()
        runtime = SessionRuntime(scheduler, { "session-${++idCounter}" })
        runtime.attachAdapter(adapter)
        runtime.onPhoneBattery(80)
        adapter.listener = object : DeviceAdapterListener {
            override fun onLinkStateChanged(state: DeviceLinkState) = Unit
            override fun onBatteryLevel(percent: Int) = Unit
            override fun onConnectionLost() = runtime.onConnectionLost()
            override fun onAdapterError(code: String) = Unit
            override fun onOutputFault(code: String) = runtime.onOutputFault()
        }
        runtime.listener = object : SessionRuntime.Listener {
            override fun onSnapshot(snapshot: SessionSnapshot) {
                snapshots += snapshot
            }
            override fun onSessionStarted(snapshot: SessionSnapshot) = Unit
            override fun onSessionFinished(record: SessionRecord, snapshot: SessionSnapshot) {
                finished += record
            }
            override fun onBreakReminder(count: Int) {
                breakReminders = count
            }
            override fun onCheckpoint(snapshot: SessionSnapshot) = Unit
        }
    }

    private fun start(request: StartRequest = StartRequest("Slow Burn #1", spec, limits)): StartResult = runtime.start(request)

    @Test
    fun startsAndSendsCappedOutput() {
        assertTrue(start() is StartResult.Started)
        scheduler.advanceBy(120_000)
        assertEquals(SessionPhase.ACTIVE, runtime.snapshot().phase)
        assertTrue(adapter.acceptedSteps.isNotEmpty())
        assertTrue("output must respect the 60% cap", adapter.acceptedSteps.all { it <= 12 })
    }

    @Test
    fun stopsAtExactlySixtyMinutes() {
        start()
        scheduler.advanceBy(3_600_000 - 1)
        assertEquals(SessionPhase.ACTIVE, runtime.snapshot().phase)
        scheduler.advanceBy(1)
        val record = finished.single()
        assertEquals(StopReason.TIME_LIMIT, record.stopReason)
        assertEquals(3_600_000L, record.durationMs)
        assertEquals(SessionPhase.STOPPED, runtime.snapshot().phase)
    }

    @Test
    fun honoursShorterUserLimit() {
        start(StartRequest("x", spec, limits.copy(sessionLimitMs = 10 * 60_000L)))
        scheduler.advanceBy(10 * 60_000L)
        assertEquals(StopReason.TIME_LIMIT, finished.single().stopReason)
        assertEquals(10 * 60_000L, finished.single().durationMs)
    }

    @Test
    fun dailyAllowanceEndsSessionWithDailyReason() {
        start(StartRequest("x", spec, limits.copy(dailyRemainingMs = 5 * 60_000L)))
        scheduler.advanceBy(5 * 60_000L)
        assertEquals(StopReason.DAILY_LIMIT, finished.single().stopReason)
    }

    @Test
    fun preferenceChangesDoNotResetTheTimer() {
        start(StartRequest("x", spec, limits.copy(sessionLimitMs = 20 * 60_000L)))
        scheduler.advanceBy(15 * 60_000L)
        repeat(5) {
            runtime.updateSpec(spec.copy(variationSeed = it, targetLevel = 0.5))
            runtime.updateLimits(limits.copy(sessionLimitMs = 20 * 60_000L, intensityCap = 0.5))
            scheduler.advanceBy(60_000L)
        }
        assertEquals(StopReason.TIME_LIMIT, finished.single().stopReason)
        assertEquals(20 * 60_000L, finished.single().durationMs)
    }

    @Test
    fun lengtheningTheLimitMidSessionIsIgnored() {
        start(StartRequest("x", spec, limits.copy(sessionLimitMs = 10 * 60_000L)))
        scheduler.advanceBy(5 * 60_000L)
        runtime.updateLimits(limits.copy(sessionLimitMs = 60 * 60_000L))
        scheduler.advanceBy(5 * 60_000L)
        assertEquals(StopReason.TIME_LIMIT, finished.single().stopReason)
    }

    @Test
    fun shorteningBelowElapsedStopsImmediately() {
        start()
        scheduler.advanceBy(30 * 60_000L)
        runtime.updateLimits(limits.copy(sessionLimitMs = 20 * 60_000L))
        assertEquals(StopReason.TIME_LIMIT, finished.single().stopReason)
    }

    @Test
    fun batteryCutoffAtExactlyFifteenPercent() {
        start()
        scheduler.advanceBy(60_000)
        runtime.onPhoneBattery(16)
        assertEquals(SessionPhase.ACTIVE, runtime.snapshot().phase)
        runtime.onPhoneBattery(15)
        assertEquals(StopReason.PHONE_BATTERY_LOW, finished.single().stopReason)
    }

    @Test
    fun cannotStartAtOrBelowFifteenPercent() {
        runtime.onPhoneBattery(15)
        assertEquals(StartResult.Refused(StartRefusal.PHONE_BATTERY_LOW), start())
        runtime.onPhoneBattery(16)
        assertTrue(start() is StartResult.Started)
    }

    @Test
    fun chargingDoesNotResumeASession() {
        start()
        runtime.onPhoneBattery(14)
        runtime.onPhoneBattery(100)
        scheduler.advanceBy(60_000)
        assertEquals(SessionPhase.STOPPED, runtime.snapshot().phase)
        assertEquals(1, finished.size)
    }

    @Test
    fun emergencyStopRevokesOutputImmediately() {
        start()
        scheduler.advanceBy(30_000)
        val sentBefore = adapter.acceptedSteps.size
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(10 * 60_000L)
        assertEquals("no output after stop", sentBefore, adapter.acceptedSteps.size)
        assertEquals(StopReason.EMERGENCY_STOP, finished.single().stopReason)
        assertEquals(StopConfirmation.ACKNOWLEDGED, finished.single().stopConfirmation)
        assertEquals(0, scheduler.pendingCount())
    }

    @Test
    fun duplicateAndRapidStopRequestsAreHarmless() {
        start()
        repeat(50) { runtime.stop(StopReason.EMERGENCY_STOP) }
        runtime.stop(StopReason.TIME_LIMIT)
        assertEquals(1, adapter.stopCalls)
        assertEquals(StopReason.EMERGENCY_STOP, finished.single().stopReason)
    }

    @Test
    fun staleOutputFromOldTokenIsRejectedByAdapter() {
        start()
        scheduler.advanceBy(5_000)
        runtime.stop(StopReason.EMERGENCY_STOP)
        // Something still holding the old token tries to send.
        adapter.setIntensity(1L, 20)
        assertEquals(1, adapter.rejectedSteps)
    }

    @Test
    fun newSessionTokenDoesNotReviveOldCallbacks() {
        start()
        scheduler.advanceBy(1_000)
        runtime.stop(StopReason.EMERGENCY_STOP)
        start(StartRequest("second", spec, limits.copy(sessionLimitMs = 5 * 60_000L)))
        scheduler.advanceBy(5 * 60_000L)
        assertEquals(2, finished.size)
        assertEquals(StopReason.TIME_LIMIT, finished[1].stopReason)
        assertEquals(5 * 60_000L, finished[1].durationMs)
    }

    @Test
    fun connectionLossEndsSessionUnconfirmedAndReconnectDoesNotResume() {
        start()
        scheduler.advanceBy(10_000)
        adapter.dropLink()
        val record = finished.single()
        assertEquals(StopReason.CONNECTION_LOST, record.stopReason)
        assertEquals(StopConfirmation.UNCONFIRMED, record.stopConfirmation)
        assertEquals(SessionPhase.STOP_UNCONFIRMED, runtime.snapshot().phase)
        adapter.connect()
        scheduler.advanceBy(60_000)
        assertEquals(SessionPhase.STOP_UNCONFIRMED, runtime.snapshot().phase)
        assertEquals(1, finished.size)
    }

    @Test
    fun hangingDeviceStopIsResolvedAsUnconfirmedByGuard() {
        adapter.stopBehaviour = FakeDeviceAdapter.StopBehaviour.Hang
        start()
        runtime.stop(StopReason.EMERGENCY_STOP)
        assertEquals(SessionPhase.STOPPING, runtime.snapshot().phase)
        scheduler.advanceBy(SessionRuntime.STOP_GUARD_MS)
        assertEquals(StopConfirmation.UNCONFIRMED, finished.single().stopConfirmation)
        assertEquals(SessionPhase.STOP_UNCONFIRMED, runtime.snapshot().phase)
    }

    @Test
    fun lateStopCallbackAfterGuardIsIgnored() {
        adapter.stopBehaviour = FakeDeviceAdapter.StopBehaviour.Deferred
        start()
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(SessionRuntime.STOP_GUARD_MS)
        adapter.completePendingStop(StopConfirmation.ACKNOWLEDGED)
        assertEquals(1, finished.size)
        assertEquals(StopConfirmation.UNCONFIRMED, finished.single().stopConfirmation)
    }

    @Test
    fun cannotStartWhileStopping() {
        adapter.stopBehaviour = FakeDeviceAdapter.StopBehaviour.Deferred
        start()
        runtime.stop(StopReason.EMERGENCY_STOP)
        assertEquals(StartResult.Refused(StartRefusal.STOP_IN_PROGRESS), start())
        adapter.completePendingStop(StopConfirmation.ACKNOWLEDGED)
        assertEquals(SessionPhase.STOPPED, runtime.snapshot().phase)
        assertTrue(start() is StartResult.Started)
    }

    @Test
    fun cannotStartTwice() {
        start()
        assertEquals(StartResult.Refused(StartRefusal.ALREADY_ACTIVE), start())
    }

    @Test
    fun refusesWithoutReadyDevice() {
        adapter.linkState = DeviceLinkState.UNSUPPORTED
        assertEquals(StartResult.Refused(StartRefusal.DEVICE_NOT_READY), start())
        runtime.attachAdapter(null)
        assertEquals(StartResult.Refused(StartRefusal.DEVICE_NOT_READY), start())
    }

    @Test
    fun timerContinuesFromMonotonicClockAcrossSnapshots() {
        start()
        scheduler.advanceBy(123_456)
        // A recreated UI asks for a snapshot: elapsed comes from the core clock, not the UI.
        assertEquals(123_456L, runtime.snapshot().elapsedMs)
    }

    @Test
    fun recordsRealActivityOnly() {
        start()
        scheduler.advanceBy(90_000)
        runtime.stop(StopReason.EMERGENCY_STOP)
        val record = finished.single()
        assertTrue(record.samples.isNotEmpty())
        assertTrue(record.samples.all { it in 0..60 })
        assertTrue(record.peakPercent <= 60)
        assertNotNull(record.spec)
    }

    @Test
    fun breakRemindersFireWithoutStoppingTheSession() {
        start(StartRequest("x", spec, limits.copy(breakReminderIntervalMs = 10 * 60_000L)))
        scheduler.advanceBy(25 * 60_000L)
        assertEquals(2, breakReminders)
        assertEquals(SessionPhase.ACTIVE, runtime.snapshot().phase)
    }

    @Test
    fun profileChangeStopsAndNeverResumes() {
        start()
        scheduler.advanceBy(60_000)
        val sent = adapter.acceptedSteps.size
        runtime.stop(StopReason.PROFILE_CHANGE)
        scheduler.advanceBy(30 * 60_000L)
        assertEquals(StopReason.PROFILE_CHANGE, finished.single().stopReason)
        assertEquals(sent, adapter.acceptedSteps.size)
        assertEquals(SessionPhase.STOPPED, runtime.snapshot().phase)
    }

    @Test
    fun wellbeingStopIsAnOrdinaryImmediateStop() {
        start()
        runtime.stop(StopReason.WELLBEING_STOP)
        assertEquals(StopReason.WELLBEING_STOP, finished.single().stopReason)
        assertEquals(1, adapter.stopCalls)
    }

    @Test
    fun invalidLimitsAreRefused() {
        val result = start(StartRequest("x", spec, limits.copy(sessionLimitMs = 61 * 60_000L)))
        assertEquals(StartResult.Refused(StartRefusal.INVALID_LIMITS), result)
        assertFalse(runtime.isActive)
    }
}
