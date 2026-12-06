package app.velvet.core

import app.velvet.bluetooth.lovense.LovenseModel
import app.velvet.bluetooth.lovense.LovenseModels
import app.velvet.testing.FakeDeviceAdapter
import app.velvet.testing.ManualScheduler
import app.velvet.testing.SimulatedLovenseDevice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pineapples in every runtime state, through the real runtime and the real
 * Lovense command pipeline in virtual time. One press must always be enough.
 */
class EmergencyStopTest {
    private val scheduler = ManualScheduler()
    private val finished = mutableListOf<SessionRecord>()
    private val edge: LovenseModel = LovenseModels.ALL.first { it.identifier == "P" }
    private val lush: LovenseModel = LovenseModels.ALL.first { it.identifier == "S" }
    private var ids = 0

    private fun runtimeWith(device: DeviceAdapter): SessionRuntime {
        val runtime = SessionRuntime(scheduler, { "s${++ids}" })
        runtime.attachAdapter(device)
        runtime.onPhoneBattery(80)
        device.listener = object : DeviceAdapterListener {
            override fun onLinkStateChanged(state: DeviceLinkState) = Unit
            override fun onBatteryLevel(percent: Int) = Unit
            override fun onConnectionLost() = runtime.onConnectionLost()
            override fun onAdapterError(code: String) = Unit
            override fun onOutputFault(code: String) = runtime.onOutputFault()
            override fun onCommand(event: CommandEvent) = runtime.diagnostics.onCommand(event)
        }
        runtime.listener = object : SessionRuntime.Listener {
            override fun onSnapshot(snapshot: SessionSnapshot) = Unit
            override fun onSessionStarted(snapshot: SessionSnapshot) = Unit
            override fun onSessionFinished(record: SessionRecord, snapshot: SessionSnapshot) {
                finished += record
            }
            override fun onBreakReminder(count: Int) = Unit
            override fun onCheckpoint(snapshot: SessionSnapshot) = Unit
        }
        return runtime
    }

    private val spec = PatternSpec(IntensityStyle.HIGH, Waveform.INTENSE, PatternFlow.WAVE, SessionMode.SADISTIC, 0.8, 5)
    private val limits = SessionLimits(30 * 60_000L, 1.0, null, null)

    private fun request(transition: TransitionStyle = TransitionStyle.FLOWING) = StartRequest("t", spec, limits, transition)

    private fun running(model: LovenseModel = edge, writeOnly: Boolean = false): Pair<SimulatedLovenseDevice, SessionRuntime> {
        val device = SimulatedLovenseDevice(scheduler, model)
        if (writeOnly) device.repliesOk = false
        val runtime = runtimeWith(device)
        assertTrue(runtime.start(request()) is StartResult.Started)
        scheduler.advanceBy(60_000)
        assertTrue("running before the press: ${device.levels()}", device.levels().any { it > 0 })
        return device to runtime
    }

    @Test fun `one press stops both motors even when the device loses the first stop`() {
        val (device, runtime) = running()
        device.lostWrites = 2 // both deliver-pass stops vanish inside the device
        runtime.emergencyStop()
        scheduler.advanceBy(400)
        assertEquals("the confirm pass stopped both motors", listOf(0, 0), device.levels())
        scheduler.advanceBy(5_000)
        assertEquals(1, finished.size)
        assertEquals(StopReason.EMERGENCY_STOP, finished.single().stopReason)
        // Replies owed for the lost writes can't be told apart from the confirm replies,
        // so Velvet reports "sent", never more than the evidence supports.
        assertEquals(StopConfirmation.COMMAND_SENT, finished.single().stopConfirmation)
    }

    @Test fun `one press stops a device that never acknowledges, and says so honestly`() {
        val (device, runtime) = running(writeOnly = true)
        device.lostWrites = 1
        runtime.emergencyStop()
        scheduler.advanceBy(1_000)
        assertEquals(listOf(0, 0), device.levels())
        assertEquals(StopConfirmation.COMMAND_SENT, finished.single().stopConfirmation)
    }

    @Test fun `the second motor is told to stop without waiting for the first motor's reply`() {
        val (device, runtime) = running()
        device.ackLatencyMs = 900 // slow replies
        val before = device.received.size
        val pressedAt = scheduler.nowElapsedMs()
        runtime.emergencyStop()
        scheduler.advanceBy(100)
        val sent = device.received.drop(before)
        val second = sent.firstOrNull { it.second == "Vibrate2:0;" }
        assertTrue("motor 2 stop sent: $sent", second != null && second.first - pressedAt < 100)
    }

    @Test fun `pressing again while stopping changes nothing and never restarts output`() {
        val (device, runtime) = running()
        runtime.emergencyStop()
        repeat(5) { runtime.emergencyStop() }
        scheduler.advanceBy(60_000)
        assertEquals(1, finished.size)
        assertEquals(listOf(0, 0), device.levels())
        assertTrue(device.outputCommands().takeLast(4).all { it.endsWith(":0;") })
    }

    @Test fun `a press after the session ended still tells the device to stop`() {
        val (device, runtime) = running()
        runtime.emergencyStop()
        scheduler.advanceBy(2_000)
        val before = device.received.size
        // Something left it running (here: a test poke), the session is over.
        device.restoreLink()
        runtime.emergencyStop()
        assertEquals(SessionRuntime.STANDALONE_PENDING, runtime.snapshot().standaloneStop)
        scheduler.advanceBy(2_000)
        val after = device.received.drop(before).map { it.second }
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;", "Vibrate2:0;"), after)
        assertEquals("ACKNOWLEDGED", runtime.snapshot().standaloneStop)
        assertEquals("no new session was created", 1, finished.size)
        assertNotEquals(SessionPhase.ACTIVE, runtime.snapshot().phase)
    }

    @Test fun `a press with no session and no device does nothing and reports nothing`() {
        val runtime = SessionRuntime(scheduler, { "s" })
        runtime.emergencyStop()
        assertEquals(null, runtime.snapshot().standaloneStop)
        assertTrue(runtime.diagnostics.stops.toList().any { "nothing to send" in it.text })
    }

    @Test fun `no session can start while a standalone stop is still being sent`() {
        val fake = FakeDeviceAdapter(FakeDeviceAdapter.StopBehaviour.Deferred)
        val runtime = runtimeWith(fake)
        runtime.emergencyStop()
        assertEquals(StartResult.Refused(StartRefusal.STOP_IN_PROGRESS), runtime.start(request()))
        fake.completePendingStop(StopConfirmation.ACKNOWLEDGED)
        assertTrue(runtime.start(request()) is StartResult.Started)
    }

    @Test fun `Pineapples bypasses smoothing on single-motor devices too`() {
        val (device, runtime) = running(lush)
        val pressedAt = scheduler.nowElapsedMs()
        runtime.emergencyStop()
        scheduler.advanceBy(200)
        assertEquals(listOf(0), device.levels())
        val zeroAt = device.timeline.last().atMs
        assertTrue("stopped ${zeroAt - pressedAt} ms after the press", zeroAt - pressedAt <= 50)
    }

    @Test fun `stale ticks after a stop never produce output`() {
        val (device, runtime) = running()
        runtime.emergencyStop()
        scheduler.advanceBy(1_000)
        val frames = device.requestedFrames.size
        scheduler.advanceBy(10 * 60_000)
        assertEquals(frames, device.requestedFrames.size)
        assertEquals(0, runtime.snapshot().currentPercent)
    }

    @Test fun `a link drop during the stop resolves as unconfirmed, never as stopped`() {
        val (device, runtime) = running()
        runtime.emergencyStop()
        device.dropLink()
        scheduler.advanceBy(5_000)
        assertEquals(StopConfirmation.UNCONFIRMED, finished.single().stopConfirmation)
    }

    @Test fun `the stop lifecycle is recorded for diagnostics`() {
        val (_, runtime) = running()
        runtime.emergencyStop(inputLatencyMs = 12)
        scheduler.advanceBy(5_000)
        val events = runtime.diagnostics.stops.toList().map { it.text }
        assertTrue(events.first(), events.first().startsWith("Pineapples pressed (session ACTIVE); touch to native 12 ms"))
        // Invalidation happens in the same instant as the press, timed from it.
        assertTrue(events.toString(), events.any { it.startsWith("+0 ms  Session invalidated (EMERGENCY_STOP)") })
        assertTrue(events.last(), events.last().contains("Stop result: "))
        // Each motor's stop is timed from the press, so app, Bluetooth and
        // device delays can be told apart.
        for (motor in listOf("Vibrate1:0;", "Vibrate2:0;")) {
            val line = events.first { it.contains("$motor transmitted") }
            val ms = Regex("^\\+(\\d+) ms").find(line)!!.groupValues[1].toLong()
            assertTrue("$motor transmitted $ms ms after the press", ms < 200)
        }
        assertTrue(runtime.diagnostics.count(CommandKind.STOP, CommandStage.WRITTEN) >= 4)
    }

    @Test fun `follow-music sessions are refused on physical devices and allowed on the simulation`() {
        val fake = FakeDeviceAdapter()
        val runtime = runtimeWith(fake)
        val music = spec.copy(source = PatternSource.MUSIC)
        assertEquals(
            StartResult.Refused(StartRefusal.MUSIC_NEEDS_SIMULATED_DEVICE),
            runtime.start(StartRequest("m", music, limits)),
        )
        val sim = app.velvet.bluetooth.SimulatedDeviceAdapter(scheduler)
        val r2 = runtimeWith(sim)
        sim.connect()
        scheduler.advanceBy(1_000)
        assertTrue(r2.start(StartRequest("m", music, limits)) is StartResult.Started)
    }
}
