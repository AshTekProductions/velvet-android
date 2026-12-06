package app.velvet.resonance

import app.velvet.resonance.dsp.AnalysisFrame
import app.velvet.resonance.dsp.MusicAnalyser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

/**
 * End to end on the JVM: analyser → hub → a 33 ms visual reader trailing the
 * analysis by an output-buffer latency, as the bridge does during playback.
 * The signal is the emulator fixture click_120bpm_90s.wav: a soft 60 Hz thump
 * on every beat at 120 BPM over a quiet 220 Hz drone, 4 kHz ticks off-beat.
 */
class PlaybackReadTest {
    private fun fixture(rate: Int, seconds: Int) = FloatArray(rate * seconds) { i ->
        val t = i.toDouble() / rate
        var v = 0.08 * sin(2 * PI * 220 * t)
        val beat = t % 0.5
        if (beat < 0.08) v += 0.7 * exp(-beat * 40) * sin(2 * PI * 60 * beat)
        val off = (t + 0.25) % 0.5
        if (off < 0.01) v += 0.4 * exp(-off * 600) * sin(2 * PI * 4000 * off)
        (v * 0.35).toFloat()
    }

    @Test fun `a trailing visual reader sees about one low hit per beat`() {
        val rate = 44_100
        val x = fixture(rate, 20)
        val hub = AnalysisHub()
        val analyser = MusicAnalyser(rate).apply { reset(0, "t") }
        val out = AnalysisFrame()
        var reads = 0
        var misses = 0
        var kicks = 0
        var pushed = 0
        var readUs = 2_000_000L // after the tempo and thresholds settle
        val latencyUs = 200_000L
        while (pushed < x.size) {
            val n = minOf(2048, x.size - pushed)
            analyser.push(x.copyOfRange(pushed, pushed + n), n, hub::commit)
            pushed += n
            val analysedUs = pushed * 1_000_000L / rate
            while (readUs < analysedUs - latencyUs) {
                if (hub.frameAt("t", readUs, out)) {
                    reads++
                    if (out.kickOnset) kicks++
                } else {
                    misses++
                }
                readUs += 33_000
            }
        }
        val beats = (analysedUsEnd(x.size, rate) - latencyUs - 2_000_000L) / 500_000L
        println("reads $reads, misses $misses, low hits seen $kicks of about $beats beats, tempo ${out.tempoBpm}")
        assertEquals(0, misses)
        assertTrue("low hits $kicks of $beats", kicks >= beats * 0.9 && kicks <= beats * 1.1)
        assertEquals(120.0, out.tempoBpm.toDouble(), 1.5)
    }

    private fun analysedUsEnd(samples: Int, rate: Int) = samples * 1_000_000L / rate
}
