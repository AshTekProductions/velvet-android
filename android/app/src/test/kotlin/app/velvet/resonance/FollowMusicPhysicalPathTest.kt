package app.velvet.resonance

import app.velvet.bluetooth.lovense.CompatibilityStatus
import app.velvet.bluetooth.lovense.LovenseModel
import app.velvet.bluetooth.lovense.LovenseModels
import app.velvet.core.CommandEvent
import app.velvet.core.DeviceAdapterListener
import app.velvet.core.DeviceLinkState
import app.velvet.core.IntensityStyle
import app.velvet.core.PatternFlow
import app.velvet.core.PatternSource
import app.velvet.core.PatternSpec
import app.velvet.core.SessionLimits
import app.velvet.core.SessionMode
import app.velvet.core.SessionRecord
import app.velvet.core.SessionRuntime
import app.velvet.core.SessionSnapshot
import app.velvet.core.StartRefusal
import app.velvet.core.StartRequest
import app.velvet.core.StartResult
import app.velvet.core.StopReason
import app.velvet.core.Waveform
import app.velvet.resonance.dsp.MusicAnalyser
import app.velvet.testing.ManualScheduler
import app.velvet.testing.SimulatedLovenseDevice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

/**
 * Follow Music on the physical path, simulated: the real runtime, the real
 * Lovense command pipeline and a simulated Edge 2 that answers like the
 * hardware (writes take 10 ms, "OK;" after 40 ms, or no "OK;" at all).
 *
 * The production gate refuses music for any model not physically validated.
 * The Edge (stop checked on a physical Edge 2) is the only one allowed;
 * music timing on the real device is still to be checked.
 * Nothing here is evidence of physical behaviour.
 */
class FollowMusicPhysicalPathTest {
    private val rate = 44_100
    private val scheduler = ManualScheduler()
    private val clock = MusicClock(scheduler::nowElapsedMs)
    private val hub = AnalysisHub()
    private val follower = MusicFollower(hub, clock)
    private val analyser = MusicAnalyser(rate)
    private val edge: LovenseModel = LovenseModels.ALL.first { it.identifier == "P" }
    private val dolce: LovenseModel = LovenseModels.ALL.first { it.identifier == "J" }
    private val finished = mutableListOf<SessionRecord>()

    // 120 BPM: a low thump on every beat, a high tick off the beat, over a quiet drone.
    private val song = FloatArray(rate * 90) { i ->
        val t = i.toDouble() / rate
        var v = 0.08 * sin(2 * PI * 220 * t)
        val beat = t % 0.5
        if (beat < 0.08) v += 0.7 * exp(-beat * 40) * sin(2 * PI * 60 * beat)
        val off = (t + 0.25) % 0.5
        if (off < 0.01) v += 0.4 * exp(-off * 600) * sin(2 * PI * 4000 * off)
        (v * 0.35).toFloat()
    }
    private var analysed = 0

    private fun analyseHeardPlusBuffer() {
        if (!clock.snapshot.playing) return
        val until = minOf(song.size, ((clock.positionUs() / 1000 + 200) * rate / 1000).toInt())
        while (analysed < until) {
            val n = minOf(1024, until - analysed)
            analyser.push(song.copyOfRange(analysed, analysed + n), n, hub::commit)
            analysed += n
        }
    }

    /** Runs [ms] of playback in 10 ms steps; returns each motor's level every 10 ms. */
    private fun play(device: SimulatedLovenseDevice, ms: Long): List<List<Int>> {
        val seen = mutableListOf<List<Int>>()
        var t = 0L
        while (t < ms) {
            analyseHeardPlusBuffer()
            scheduler.advanceBy(10)
            t += 10
            seen += device.levels()
        }
        return seen
    }

    private fun runtimeFor(device: SimulatedLovenseDevice): SessionRuntime {
        val runtime = SessionRuntime(scheduler, { "m${finished.size}" }, music = follower)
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

    private val musicSpec = PatternSpec(IntensityStyle.MEDIUM, Waveform.FLUCTUATING, PatternFlow.WAVE, SessionMode.ADAPTIVE, 1.0, 5)
        .copy(source = PatternSource.MUSIC)

    private fun start(runtime: SessionRuntime, shares: List<Double>? = null): StartResult {
        analyser.reset(0, "song")
        clock.publish("song", 0, playing = true, speed = 1f)
        return runtime.start(StartRequest("m", musicSpec, SessionLimits(30 * 60_000L, 1.0, null, null, shares)))
    }

    private fun following(writeOnly: Boolean = false, shares: List<Double>? = null): Pair<SimulatedLovenseDevice, SessionRuntime> {
        val device = SimulatedLovenseDevice(scheduler, edge)
        if (writeOnly) device.repliesOk = false
        val runtime = runtimeFor(device)
        assertTrue(start(runtime, shares) is StartResult.Started)
        return device to runtime
    }

    @Test fun `only the stop-validated Edge may follow music, every other model stays locked`() {
        assertEquals(CompatibilityStatus.HARDWARE_VALIDATED, edge.status)
        for (model in LovenseModels.ALL.filter { it.controllable && it.identifier != "P" }) {
            assertTrue("${model.name} is not validated", model.status != CompatibilityStatus.HARDWARE_VALIDATED)
        }
        val device = SimulatedLovenseDevice(scheduler, dolce)
        val runtime = runtimeFor(device)
        assertEquals(StartResult.Refused(StartRefusal.MUSIC_NEEDS_SIMULATED_DEVICE), start(runtime))
        play(device, 2_000)
        assertTrue("nothing was sent to the motors", device.outputCommands().isEmpty())
    }

    @Test fun `both motors follow the beat for minutes without faults or a command backlog`() {
        val (device, runtime) = following()
        play(device, 5_000)
        val writesBefore = device.outputCommands().size
        val seen = play(device, 60_000)
        assertTrue("session still running", runtime.isActive)
        assertTrue("no output faults: ${device.outputFaults}", device.outputFaults.isEmpty())
        for (motor in 0..1) {
            val levels = seen.map { it[motor] }
            assertTrue("motor ${motor + 1} moves with the music: ${levels.min()}..${levels.max()}", levels.max() - levels.min() >= 3)
        }
        val perSecond = (device.outputCommands().size - writesBefore) / 60.0
        assertTrue("motor commands per second: $perSecond", perSecond <= 20.0)
        assertTrue("beats reached the session: ${runtime.musicHitsUsed}", runtime.musicHitsUsed >= 100)
        assertTrue("motor levels lag the heard beat by under 150 ms", beatLagMs(device) < 150)
    }

    /** Median delay from each heard beat to the next rise of motor 1. */
    private fun beatLagMs(device: SimulatedLovenseDevice): Long {
        val rises = device.timeline.filter { it.motor == 0 }.zipWithNext()
            .filter { (a, b) -> b.level > a.level }.map { it.second.atMs }
        val startMs = rises.first()
        val lags = rises.mapNotNull { at ->
            // Playback started at virtual time 0; beats are every 500 ms of music.
            val lag = at % 500
            lag.takeIf { at > startMs + 5_000 }
        }
        return lags.sorted()[lags.size / 2]
    }

    @Test fun `pausing the music brings both motors to zero and resuming follows again`() {
        val (device, runtime) = following()
        play(device, 10_000)
        clock.publish("song", clock.positionUs() / 1000, playing = false, speed = 1f)
        val paused = play(device, 3_000)
        assertEquals("both motors at 0 within a second of pausing", listOf(0, 0), paused[100])
        assertTrue("stays still while paused", paused.drop(100).all { it == listOf(0, 0) })
        assertTrue("the session itself keeps running (music does not end it)", runtime.isActive)
        clock.publish("song", clock.positionUs() / 1000, playing = true, speed = 1f)
        assertTrue(play(device, 5_000).any { it.max() > 0 })
    }

    @Test fun `Pineapples during Follow Music stops both motors at once and nothing follows`() {
        for (writeOnly in listOf(false, true)) {
            finished.clear()
            val (device, runtime) = following(writeOnly)
            play(device, 15_000)
            assertTrue("running before the press", device.levels().max() > 0)
            val pressAt = scheduler.nowElapsedMs()
            runtime.emergencyStop()
            play(device, 3_000)
            val stoppedAt = (0..1).map { m -> device.timeline.last { it.motor == m }.let { c -> if (c.level == 0) c.atMs else Long.MAX_VALUE } }
            for (m in 0..1) assertTrue("motor ${m + 1} at 0 ${stoppedAt[m] - pressAt} ms after the press (writeOnly=$writeOnly)", stoppedAt[m] - pressAt <= 60)
            val after = device.received.filter { it.first > pressAt }.map { it.second }
            assertTrue("only stops after the press: $after", after.filter { it.startsWith("Vibrate") }.all { it.endsWith(":0;") })
            assertEquals(StopReason.EMERGENCY_STOP, finished.single().stopReason)
            assertEquals(listOf(0, 0), device.levels())
        }
    }

    @Test fun `a motor switched off in Preferences never moves with the music`() {
        val (device, runtime) = following(shares = listOf(1.0, 0.0))
        val seen = play(device, 20_000)
        assertTrue(runtime.isActive)
        assertTrue("motor 1 follows", seen.any { it[0] > 0 })
        assertTrue("motor 2 stays off", seen.all { it[1] == 0 })
        assertTrue("nothing non-zero sent to motor 2", device.outputCommands().filter { it.startsWith("Vibrate2:") }.all { it == "Vibrate2:0;" })
    }
}
