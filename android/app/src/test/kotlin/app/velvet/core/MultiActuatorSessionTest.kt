package app.velvet.core

import app.velvet.bluetooth.lovense.LovenseCommandPipeline
import app.velvet.bluetooth.lovense.LovenseModel
import app.velvet.bluetooth.lovense.LovenseModels
import app.velvet.testing.ManualScheduler
import app.velvet.testing.SimulatedLovenseDevice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * The real session runtime and the real Lovense command pipeline, driving
 * simulated hardware in virtual time. Physical behaviour is NOT validated by
 * these tests; they prove what Velvet sends, when, and how it reacts.
 */
class MultiActuatorSessionTest {
    private val scheduler = ManualScheduler()
    private val finished = mutableListOf<SessionRecord>()
    private var idCounter = 0
    private lateinit var device: SimulatedLovenseDevice
    private lateinit var runtime: SessionRuntime

    private val edge: LovenseModel = LovenseModels.ALL.first { it.identifier == "P" }
    private val lush: LovenseModel = LovenseModels.ALL.first { it.identifier == "S" }
    private val flexer: LovenseModel = LovenseModels.ALL.first { it.identifier == "EI" }

    private fun spec(
        waveform: Waveform = Waveform.FLUCTUATING,
        flow: PatternFlow = PatternFlow.WAVE,
        style: IntensityStyle = IntensityStyle.HIGH,
        target: Double = 1.0,
    ) = PatternSpec(style, waveform, flow, SessionMode.ADAPTIVE, target, 1234)

    private fun limits(cap: Double = 1.0, shares: List<Double>? = null, minutes: Long = 60) =
        SessionLimits(minutes * 60_000L, cap, null, null, shares)

    private fun connect(model: LovenseModel) {
        device = SimulatedLovenseDevice(scheduler, model)
        runtime = SessionRuntime(scheduler, { "s-${++idCounter}" })
        runtime.attachAdapter(device)
        runtime.onPhoneBattery(80)
        device.listener = object : DeviceAdapterListener {
            override fun onLinkStateChanged(state: DeviceLinkState) = Unit
            override fun onBatteryLevel(percent: Int) = Unit
            override fun onConnectionLost() = runtime.onConnectionLost()
            override fun onAdapterError(code: String) = Unit
            override fun onOutputFault(code: String) = runtime.onOutputFault()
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
    }

    private fun start(
        spec: PatternSpec = spec(),
        limits: SessionLimits = limits(),
        transition: TransitionStyle = TransitionStyle.SMOOTH,
    ): StartResult = runtime.start(StartRequest("Test #1", spec, limits, transition))

    /** Physical level of [motor] sampled every [stepMs] over [durationMs], from the timeline. */
    private fun samples(motor: Int, durationMs: Long, stepMs: Long = 250): List<Int> {
        val changes = device.timeline.filter { it.motor == motor }
        var level = 0
        var i = 0
        val out = ArrayList<Int>()
        var t = 0L
        while (t <= durationMs) {
            while (i < changes.size && changes[i].atMs <= t) level = changes[i++].level
            out += level
            t += stepMs
        }
        return out
    }

    // ---- Independent addressing ----

    @Test fun `each Edge motor is addressed on its own channel`() {
        connect(edge)
        start(limits = limits(shares = listOf(1.0, 0.0)))
        scheduler.advanceBy(60_000)
        val cmds = device.outputCommands()
        assertTrue(cmds.any { it.startsWith("Vibrate1:") && it != "Vibrate1:0;" })
        assertTrue("motor 2 switched off: only zeros", cmds.filter { it.startsWith("Vibrate2:") }.all { it == "Vibrate2:0;" })
        assertTrue(cmds.none { it.startsWith("Vibrate:") })
        assertEquals(0, device.levels()[1])
        assertTrue(device.levels()[0] > 0)
    }

    @Test fun `switching motor 1 off drives only motor 2`() {
        connect(edge)
        start(limits = limits(shares = listOf(0.0, 1.0)))
        scheduler.advanceBy(60_000)
        assertTrue(samples(0, 60_000).all { it == 0 })
        assertTrue(samples(1, 60_000).any { it > 0 })
    }

    @Test fun `motors move independently instead of mirroring one signal`() {
        connect(edge)
        start(spec(waveform = Waveform.FLUCTUATING), transition = TransitionStyle.GENTLE)
        scheduler.advanceBy(5 * 60_000)
        val a = samples(0, 5 * 60_000)
        val b = samples(1, 5 * 60_000)
        val differing = a.indices.count { a[it] != b[it] }
        assertTrue("motors differ most of the time: $differing / ${a.size}", differing > a.size / 2)
        // ...but both are active together (coordinated, overlapping), not taking turns.
        val bothOn = a.indices.count { a[it] > 0 && b[it] > 0 }
        assertTrue(bothOn > a.size * 3 / 4)
    }

    @Test fun `second motor's flow cycle follows the first with an overlap`() {
        val c = ChannelChoreography.forChannels(2, 1234)
        assertEquals(ChannelTiming.IDENTITY, c.timings[0])
        val offset = c.timings[1].flowPhaseOffset
        assertTrue("offset $offset", offset in 0.18..0.32)
        assertNotEquals(1.0, c.timings[1].texturePeriodScale, 0.1)
    }

    // ---- Transitions, timing and traffic ----

    @Test fun `smooth transitions never jump`() {
        connect(edge)
        start(spec(waveform = Waveform.INTENSE), transition = TransitionStyle.SMOOTH)
        scheduler.advanceBy(3 * 60_000)
        // SMOOTH moves at most 2.0 of full scale per second: 10 steps per 250 ms tick, +1 for rounding.
        for (motor in 0..1) {
            val frames = device.requestedFrames.map { it.second[motor] }
            frames.zipWithNext().forEach { (x, y) -> assertTrue("motor $motor jumped $x -> $y", abs(y - x) <= 11) }
        }
    }

    @Test fun `instant transitions keep the old abrupt behaviour available`() {
        connect(edge)
        start(spec(waveform = Waveform.INTENSE), transition = TransitionStyle.INSTANT)
        scheduler.advanceBy(60_000)
        val m1 = device.requestedFrames.map { it.second[0] }
        assertTrue(m1.zipWithNext().any { (x, y) -> abs(y - x) >= 6 })
    }

    @Test fun `a session starts from zero and eases in`() {
        connect(edge)
        start(transition = TransitionStyle.FLOWING)
        assertEquals(listOf(0, 0), device.requestedFrames.first().second)
        scheduler.advanceBy(250)
        // FLOWING rises at most 0.6 of full scale per second: 3 steps per tick.
        assertTrue(device.requestedFrames.last().second.all { it <= 3 })
    }

    @Test fun `every frame reaches both motors within 150 ms`() {
        connect(edge)
        start()
        scheduler.advanceBy(2 * 60_000)
        val frames = device.requestedFrames
        var checked = 0
        for (i in frames.indices) {
            val (t, frame) = frames[i]
            val next = frames.getOrNull(i + 1)?.first ?: Long.MAX_VALUE
            if (next - t < 150) continue // superseded before it could settle
            if (t + 150 > scheduler.nowElapsedMs()) continue // deadline not yet simulated
            val at = t + 150
            val levels = (0..1).map { m ->
                device.timeline.lastOrNull { it.motor == m && it.atMs <= at }?.level ?: 0
            }
            assertEquals("frame at $t", frame, levels)
            checked++
        }
        assertTrue(checked > 50)
    }

    @Test fun `only changed motors are written`() {
        connect(edge)
        start()
        scheduler.advanceBy(3 * 60_000)
        var changes = 0
        var previous = listOf(-1, -1)
        for ((_, f) in device.requestedFrames) {
            changes += f.indices.count { f[it] != previous[it] }
            previous = f
        }
        assertTrue("writes ${device.pipeline.levelWrites} <= channel changes $changes", device.pipeline.levelWrites <= changes)
        // And never more than one frame per 250 ms tick.
        assertTrue(device.requestedFrames.size <= 3 * 60_000 / 250 + 1)
    }

    @Test fun `battery reads are not starved by busy output`() {
        connect(edge)
        start(spec(waveform = Waveform.INTENSE), transition = TransitionStyle.INSTANT)
        scheduler.advanceBy(5_000)
        device.requestBattery()
        scheduler.advanceBy(2_000)
        assertEquals(1, device.batteryReplies)
        assertEquals(SessionPhase.ACTIVE, runtime.snapshot().phase)
    }

    // ---- Limits ----

    @Test fun `every channel stays under the global cap and its own limit`() {
        connect(edge)
        // Adaptive learning at its most generous asks for full intensity.
        start(spec(target = 1.0), limits(cap = 0.6, shares = listOf(1.0, 0.5)), TransitionStyle.INSTANT)
        scheduler.advanceBy(10 * 60_000)
        val m1 = device.timeline.filter { it.motor == 0 }.maxOf { it.level }
        val m2 = device.timeline.filter { it.motor == 1 }.maxOf { it.level }
        assertTrue("motor 1 max $m1", m1 <= 12)
        assertTrue("motor 2 max $m2", m2 <= 6)
        assertTrue("the pattern reaches near its limit", m1 >= 10)
    }

    @Test fun `lowering a limit mid-session applies on the next tick, without smoothing`() {
        connect(edge)
        start(spec(target = 1.0), limits(cap = 1.0), TransitionStyle.FLOWING)
        scheduler.advanceBy(120_000)
        assertTrue(device.requestedFrames.takeLast(40).maxOf { it.second.max() } > 10)
        runtime.updateLimits(limits(cap = 0.25))
        scheduler.advanceBy(250)
        assertTrue(device.requestedFrames.last().second.all { it <= 5 })
    }

    @Test fun `a channel limit lowered mid-session applies immediately to that channel`() {
        connect(edge)
        start(spec(target = 1.0), limits(cap = 1.0), TransitionStyle.FLOWING)
        scheduler.advanceBy(120_000)
        runtime.updateLimits(limits(cap = 1.0, shares = listOf(1.0, 0.0)))
        scheduler.advanceBy(250)
        assertEquals(0, device.requestedFrames.last().second[1])
        assertTrue(device.requestedFrames.last().second[0] > 0)
    }

    @Test fun `every motor switched off refuses to start`() {
        connect(edge)
        val result = start(limits = limits(shares = listOf(0.0, 0.0)))
        assertEquals(StartResult.Refused(StartRefusal.NO_OUTPUT_ENABLED), result)
        assertTrue(device.received.isEmpty())
    }

    @Test fun `out of range channel limits are refused`() {
        connect(edge)
        assertEquals(StartResult.Refused(StartRefusal.INVALID_LIMITS), start(limits = limits(shares = listOf(1.0, 1.5))))
        assertEquals(StartResult.Refused(StartRefusal.INVALID_LIMITS), start(limits = limits(shares = listOf(Double.NaN))))
    }

    @Test fun `the 60 minute limit ends a two-motor session and stops both motors`() {
        connect(edge)
        start()
        scheduler.advanceBy(3_600_000)
        scheduler.advanceBy(1_000)
        assertEquals(StopReason.TIME_LIMIT, finished.single().stopReason)
        assertEquals(StopConfirmation.ACKNOWLEDGED, finished.single().stopConfirmation)
        assertEquals(listOf(0, 0), device.levels())
    }

    @Test fun `phone battery cutoff stops both motors`() {
        connect(edge)
        start()
        scheduler.advanceBy(30_000)
        runtime.onPhoneBattery(15)
        scheduler.advanceBy(1_000)
        assertEquals(StopReason.PHONE_BATTERY_LOW, finished.single().stopReason)
        assertEquals(listOf(0, 0), device.levels())
    }

    // ---- Failures ----

    @Test fun `a motor that stops acknowledging ends the session and both motors are told to stop`() {
        connect(edge)
        start()
        scheduler.advanceBy(30_000)
        device.silentMotors += 1
        scheduler.advanceBy(10_000)
        val record = finished.single()
        assertEquals(StopReason.DEVICE_ERROR, record.stopReason)
        assertNotEquals("motor 2 never confirmed", StopConfirmation.ACKNOWLEDGED, record.stopConfirmation)
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNACKNOWLEDGED), device.outputFaults)
        val all = device.received.map { it.second }
        val afterFault = all.drop(all.lastIndexOf("Vibrate1:0;"))
        assertTrue("stop sent to motor 1: $afterFault", "Vibrate1:0;" in afterFault)
        assertTrue("stop sent to motor 2: $afterFault", "Vibrate2:0;" in afterFault)
        assertTrue("no output after the stop", afterFault.all { it.endsWith(":0;") })
        assertEquals(0, device.levels()[0])
    }

    @Test fun `an Edge that never answers OK runs a full session, and its stop is reported as sent, not acknowledged`() {
        connect(edge)
        device.repliesOk = false
        start()
        scheduler.advanceBy(60_000)
        assertTrue("session still running", runtime.isActive)
        assertTrue(device.outputFaults.isEmpty())
        assertTrue("both motors were driven", (0..1).all { m -> device.timeline.any { it.motor == m && it.level > 0 } })
        // Checked every second while running.
        val checks = device.received.count { it.second == "DeviceType;" && it.first > 2_000 }
        assertTrue("check-ins: $checks", checks in 50..62)
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(2_000)
        val record = finished.single()
        assertEquals(StopReason.EMERGENCY_STOP, record.stopReason)
        assertEquals(StopConfirmation.COMMAND_SENT, record.stopConfirmation)
        assertEquals(listOf(0, 0), device.levels())
    }

    @Test fun `an Edge that never answers OK and then stops answering ends the session and is told to stop`() {
        connect(edge)
        device.repliesOk = false
        start()
        scheduler.advanceBy(30_000)
        device.answersQueries = false
        scheduler.advanceBy(3_000)
        val record = finished.single()
        assertEquals(StopReason.DEVICE_ERROR, record.stopReason)
        assertNotEquals(StopConfirmation.ACKNOWLEDGED, record.stopConfirmation)
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNRESPONSIVE), device.outputFaults)
        assertEquals(listOf(0, 0), device.levels())
    }

    @Test fun `a refused write ends the session`() {
        connect(edge)
        start()
        scheduler.advanceBy(10_000)
        device.refusedMotors += 0
        scheduler.advanceBy(2_000)
        assertEquals(StopReason.DEVICE_ERROR, finished.single().stopReason)
        assertEquals(LovenseCommandPipeline.FAULT_WRITE_FAILED, device.outputFaults.single())
    }

    @Test fun `a slow but answering motor does not end the session`() {
        connect(edge)
        device.ackLatencyMs = 600
        start()
        scheduler.advanceBy(60_000)
        assertEquals(SessionPhase.ACTIVE, runtime.snapshot().phase)
        assertTrue(device.outputFaults.isEmpty())
    }

    @Test fun `link loss mid-transition ends the session and reconnecting never resumes it`() {
        connect(edge)
        start(transition = TransitionStyle.FLOWING)
        scheduler.advanceBy(3_000) // still easing in
        device.dropLink()
        val record = finished.single()
        assertEquals(StopReason.CONNECTION_LOST, record.stopReason)
        assertEquals(StopConfirmation.UNCONFIRMED, record.stopConfirmation)
        val sent = device.received.size
        device.restoreLink()
        scheduler.advanceBy(10 * 60_000)
        assertEquals(SessionPhase.STOP_UNCONFIRMED, runtime.snapshot().phase)
        assertEquals("nothing sent after reconnecting", sent, device.received.size)
    }

    // ---- Emergency stop ----

    @Test fun `Pineapples during a coordinated transition stops both motors at once, without easing down`() {
        connect(edge)
        start(spec(target = 1.0), transition = TransitionStyle.FLOWING)
        scheduler.advanceBy(8_000)
        assertTrue("mid-ramp", device.levels().all { it in 1..19 })
        val stoppedAt = scheduler.nowElapsedMs()
        val receivedBefore = device.received.size
        runtime.stop(StopReason.EMERGENCY_STOP)
        val next = device.received.drop(receivedBefore).map { it.second }
        assertTrue("stop goes out first: $next", next.firstOrNull() == "Vibrate1:0;" || next.isEmpty())
        scheduler.advanceBy(300)
        assertEquals(listOf(0, 0), device.levels())
        val zeroAt = device.timeline.filter { it.level == 0 }.maxOf { it.atMs }
        assertTrue("both motors at 0 within ${zeroAt - stoppedAt} ms", zeroAt - stoppedAt <= 200)
        val afterStop = device.received.drop(receivedBefore).map { it.second }
        // Every motor at once (deliver pass), then again one by one (confirm pass).
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;", "Vibrate2:0;"), afterStop)
        assertEquals(StopConfirmation.ACKNOWLEDGED, finished.single().stopConfirmation)
        scheduler.advanceBy(60_000)
        assertEquals(afterStop.size, device.received.drop(receivedBefore).size)
    }

    @Test fun `Pineapples while a level write is in flight cancels the rest of the frame`() {
        connect(edge)
        device.ackLatencyMs = 200
        start(spec(target = 1.0), transition = TransitionStyle.INSTANT)
        scheduler.advanceBy(10_005) // a tick's Vibrate1 write is in flight, Vibrate2 queued
        val before = device.received.size
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(5_000)
        val after = device.received.drop(before).map { it.second }
        assertTrue("only stops after Pineapples: $after", after.all { it.endsWith(":0;") })
        assertEquals(listOf(0, 0), device.levels())
    }

    // ---- Single-motor and Flexer compatibility ----

    @Test fun `single-motor devices still get exactly one Vibrate command per change`() {
        connect(lush)
        start(limits = limits(cap = 0.6))
        scheduler.advanceBy(5 * 60_000)
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(1_000)
        val cmds = device.received.map { it.second }
        assertTrue(cmds.all { it.startsWith("Vibrate:") })
        assertTrue(cmds.dropLast(2).all { it.removePrefix("Vibrate:").removeSuffix(";").toInt() <= 12 })
        assertEquals(listOf("Vibrate:0;", "Vibrate:0;"), cmds.takeLast(2))
        assertEquals(StopConfirmation.ACKNOWLEDGED, finished.single().stopConfirmation)
        assertEquals(1, runtime.snapshot().channelPercents.size)
        // No redundant output writes: consecutive commands differ (the stop is deliberately sent twice).
        cmds.dropLast(1).zipWithNext().forEach { (a, b) -> assertNotEquals(a, b) }
    }

    @Test fun `single-motor devices ignore per-channel settings beyond their one motor`() {
        connect(lush)
        assertTrue(start(limits = limits(shares = listOf(1.0, 0.0))) is StartResult.Started)
        scheduler.advanceBy(60_000)
        assertTrue(device.levels()[0] > 0)
    }

    @Test fun `Flexer motors are set together in one packet and finger motion stays at zero`() {
        connect(flexer)
        start(limits = limits(shares = listOf(1.0, 0.5)))
        scheduler.advanceBy(2 * 60_000)
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(1_000)
        assertTrue(device.received.all { it.second.startsWith("Mply:") })
        assertTrue(device.fingerValues.isNotEmpty() && device.fingerValues.all { it == 0 })
        assertEquals("Mply:0:0:0;", device.received.last().second)
        assertEquals(listOf(0, 0), device.levels())
    }

    @Test fun `the archive records the strongest channel and real channel percents are published`() {
        connect(edge)
        start(limits = limits(shares = listOf(1.0, 0.5)), transition = TransitionStyle.INSTANT)
        scheduler.advanceBy(60_000)
        val snap = runtime.snapshot()
        assertEquals(2, snap.channelPercents.size)
        assertEquals(snap.channelPercents.max(), snap.currentPercent)
        assertTrue(snap.channelPercents[1] <= 50)
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(1_000)
        assertFalse(finished.single().samples.isEmpty())
        assertEquals(listOf(0, 0), runtime.snapshot().channelPercents)
    }

    // ---- Per-motor archive (1.3) ----

    @Test fun `the archive keeps each Edge motor, aligned with the overall graph`() {
        connect(edge)
        start(limits = limits(shares = listOf(1.0, 0.5)), transition = TransitionStyle.INSTANT)
        scheduler.advanceBy(5 * 60_000)
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(1_000)
        val record = finished.single()
        assertEquals(listOf("Motor 1", "Motor 2"), record.channels.map { it.label })
        record.channels.forEach { assertEquals(record.samples.size, it.samples.size) }
        // Motor 2 is limited to half the overall cap; motor 1 is not.
        assertTrue(record.channels[1].peakPercent <= 50)
        assertTrue(record.channels[0].peakPercent > record.channels[1].peakPercent)
        // The overall graph is the strongest motor: never below either motor.
        record.samples.indices.forEach { i ->
            assertTrue(record.samples[i] >= record.channels[0].samples[i])
            assertTrue(record.samples[i] >= record.channels[1].samples[i])
        }
        assertEquals(record.peakPercent, record.channels.maxOf { it.peakPercent })
    }

    @Test fun `single-motor records carry no per-motor traces`() {
        connect(lush)
        start()
        scheduler.advanceBy(60_000)
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(1_000)
        assertTrue(finished.single().channels.isEmpty())
        assertFalse(finished.single().samples.isEmpty())
    }

    @Test fun `Flexer motors get their own levels, never a mirrored copy`() {
        connect(flexer)
        start(limits = limits(shares = listOf(1.0, 0.5)), transition = TransitionStyle.INSTANT)
        scheduler.advanceBy(2 * 60_000)
        val packets = device.received.map { it.second }.filter { it.startsWith("Mply:") && it != "Mply:0:0:0;" }
        assertTrue(packets.isNotEmpty())
        assertTrue(
            "some packet sets the two vibrators differently: $packets",
            packets.any { p -> p.removeSuffix(";").split(':').let { it[1] != it[2] } },
        )
    }

    @Test fun `Pineapples drops a queued battery read and sends only stops`() {
        connect(edge)
        device.ackLatencyMs = 200
        start(spec(target = 1.0), transition = TransitionStyle.INSTANT)
        scheduler.advanceBy(10_005) // an output write is in flight
        device.requestBattery() // queued behind it
        val before = device.received.size
        runtime.stop(StopReason.EMERGENCY_STOP)
        scheduler.advanceBy(5_000)
        val after = device.received.drop(before).map { it.second }
        assertTrue("no query or output after Pineapples: $after", after.all { it.endsWith(":0;") })
        assertEquals(listOf(0, 0), device.levels())
    }
}
