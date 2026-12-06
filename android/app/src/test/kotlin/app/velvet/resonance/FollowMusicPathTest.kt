package app.velvet.resonance

import app.velvet.bluetooth.SimulatedDeviceAdapter
import app.velvet.core.DeviceAdapterListener
import app.velvet.core.DeviceLinkState
import app.velvet.core.CommandEvent
import app.velvet.core.IntensityStyle
import app.velvet.core.PatternFlow
import app.velvet.core.PatternSource
import app.velvet.core.PatternSpec
import app.velvet.core.SessionLimits
import app.velvet.core.SessionMode
import app.velvet.core.SessionRuntime
import app.velvet.core.StartRequest
import app.velvet.core.StartResult
import app.velvet.core.Waveform
import app.velvet.resonance.dsp.MusicAnalyser
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

/**
 * The whole Follow Music signal path on the JVM, in virtual time:
 * synthetic music → analyser → hub → follower → session runtime → the
 * simulated device. Proves analysis reaches the output, that pausing stops
 * it, and that a seek or track change never replays obsolete analysis.
 */
class FollowMusicPathTest {
    private val rate = 44_100
    private val scheduler = ManualScheduler()
    private val clock = MusicClock(scheduler::nowElapsedMs)
    private val hub = AnalysisHub()
    private val follower = MusicFollower(hub, clock)
    private val analyser = MusicAnalyser(rate)
    private val song = FloatArray(rate * 40) { i ->
        val t = i.toDouble() / rate
        var v = 0.08 * sin(2 * PI * 220 * t)
        val beat = t % 0.5
        if (beat < 0.08) v += 0.7 * exp(-beat * 40) * sin(2 * PI * 60 * beat)
        (v * 0.35).toFloat()
    }
    private var analysedSamples = 0
    private var mediaId = "song"

    /** Analysis runs ahead of what is heard by an output-buffer latency. */
    private fun analyseUpTo(positionMs: Long) {
        val until = minOf(song.size, ((positionMs + 200) * rate / 1000).toInt())
        while (analysedSamples < until) {
            val n = minOf(1024, until - analysedSamples)
            analyser.push(song.copyOfRange(analysedSamples, analysedSamples + n), n, hub::commit)
            analysedSamples += n
        }
    }

    private fun seekTo(positionMs: Long, id: String = mediaId) {
        // What ResonanceProcessor.onFlush / onMediaItemTransition do.
        hub.discardExcept(if (id == mediaId) null else id)
        mediaId = id
        analyser.reset(positionMs * 1000, id)
        analysedSamples = (positionMs * rate / 1000).toInt()
        clock.publish(id, positionMs, playing = true, speed = 1f)
    }

    /** Plays [ms] of music, sampling the device every 33 ms. */
    private fun play(device: SimulatedDeviceAdapter, ms: Long, analyse: Boolean = true): List<Int> {
        val seen = mutableListOf<Int>()
        var t = 0L
        while (t < ms) {
            if (analyse && clock.snapshot.playing) analyseUpTo(clock.positionUs() / 1000)
            scheduler.advanceBy(33)
            t += 33
            seen += device.levels().max()
        }
        return seen
    }

    private fun running(): Pair<SimulatedDeviceAdapter, SessionRuntime> {
        val device = SimulatedDeviceAdapter(scheduler)
        val runtime = SessionRuntime(scheduler, { "s" }, music = follower)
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
        device.connect()
        scheduler.advanceBy(1_000)
        analyser.reset(0, mediaId)
        clock.publish(mediaId, 0, playing = true, speed = 1f)
        val spec = PatternSpec(IntensityStyle.MEDIUM, Waveform.STEADY, PatternFlow.WAVE, SessionMode.ADAPTIVE, 1.0, 5)
            .copy(source = PatternSource.MUSIC)
        assertTrue(runtime.start(StartRequest("m", spec, SessionLimits(30 * 60_000L, 1.0, null, null))) is StartResult.Started)
        return device to runtime
    }

    @Test fun `analysis reaches the simulated device and follows the beat`() {
        val (device, runtime) = running()
        val seen = play(device, 10_000).drop(90) // after warm-up and the opening ramp
        assertTrue("music drives output: ${seen.max()}", seen.max() > 0)
        assertTrue("output moves with the beat, not a flat level", seen.max() - seen.min() >= 2)
        assertEquals("following", runtime.musicStatus)
        assertTrue("frames used: ${runtime.musicFramesUsed}", runtime.musicFramesUsed > 50)
        assertTrue("beats reach the session", runtime.musicHitsUsed >= 10)
    }

    @Test fun `pausing the music drives nothing, resuming follows again`() {
        val (device, runtime) = running()
        play(device, 8_000)
        clock.publish(mediaId, clock.positionUs() / 1000, playing = false, speed = 1f)
        val paused = play(device, 3_000)
        assertEquals("paused music drives nothing", 0, paused.takeLast(30).max())
        assertEquals("music paused", runtime.musicStatus)
        clock.publish(mediaId, clock.positionUs() / 1000, playing = true, speed = 1f)
        assertTrue(play(device, 5_000).max() > 0)
    }

    @Test fun `a seek or track change never replays obsolete analysis`() {
        val (device, runtime) = running()
        play(device, 8_000)
        seekTo(30_000)
        // Before any new analysis exists, the old frames must not be used.
        val beforeNew = play(device, 1_000, analyse = false)
        assertEquals("no analysis for the position being heard", runtime.musicStatus)
        assertEquals("falls to zero within a second", 0, beforeNew.takeLast(5).max())
        assertTrue("follows again from the new position", play(device, 4_000).max() > 0)
        assertTrue(follower.lastPositionUs >= 30_000_000)

        seekTo(0, id = "next")
        play(device, 500, analyse = false)
        assertEquals("the previous track's analysis is never used", 0, hub.size())
        assertTrue(play(device, 4_000).max() > 0)
        assertTrue(follower.lastPositionUs < 10_000_000)
    }
}
