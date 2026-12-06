package app.velvet.echo

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.sin

class EchoDspTest {
    private val rate = 48_000

    private fun tone(frames: Int, amplitude: Float = 0.5f, channels: Int = 2): FloatArray =
        FloatArray(frames * channels) { i -> (amplitude * sin(2 * Math.PI * 440 * (i / channels) / rate)).toFloat() }

    private fun peak(s: FloatArray, from: Int = 0, to: Int = s.size) = (from until to).maxOf { abs(s[it]) }

    @Test fun `silent gain produces silence`() {
        val dsp = EchoDsp(rate, 2)
        dsp.start(0)
        val s = tone(4_800)
        dsp.process(s, s.size)
        assertEquals(0f, peak(s), 0f)
    }

    @Test fun `fade-in starts silent and reaches the target`() {
        val dsp = EchoDsp(rate, 2).apply { targetGainDb = 0.0 }
        dsp.start(150)
        val s = tone(rate / 2) // 500 ms
        dsp.process(s, s.size)
        assertTrue("first 5 ms near silent", peak(s, 0, 480) < 0.02f)
        assertTrue("full after the fade", peak(s, s.size - 4_800) > 0.45f)
    }

    @Test fun `volume changes are smoothed, never a jump`() {
        val dsp = EchoDsp(rate, 1).apply { targetGainDb = -40.0 }
        dsp.start(0)
        val warm = FloatArray(rate) { 0.5f }
        dsp.process(warm, warm.size)
        dsp.targetGainDb = 0.0
        val s = FloatArray(rate / 10) { 0.5f } // 100 ms of DC so gain is visible
        dsp.process(s, s.size)
        val steps = s.toList().zipWithNext { a, b -> abs(b - a) }
        assertTrue("largest per-sample change ${steps.max()}", steps.max() < 0.001f)
        assertTrue("reached most of the new level", s.last() > 0.35f)
    }

    @Test fun `limiter keeps a loud recording at or below -1 dBFS`() {
        val dsp = EchoDsp(rate, 2).apply { targetGainDb = 12.0 }
        dsp.start(0)
        val s = tone(rate, amplitude = 0.9f)
        dsp.process(s, s.size)
        assertTrue("peak ${peak(s)}", peak(s) <= EchoDsp.LIMIT.toFloat() + 1e-4f)
    }

    @Test fun `with the limiter off the final guard still prevents clipping`() {
        val dsp = EchoDsp(rate, 1).apply { targetGainDb = 12.0; limiterEnabled = false }
        dsp.start(0)
        val s = FloatArray(4_800) { 0.9f }
        dsp.process(s, s.size)
        assertTrue(peak(s) <= 1f)
    }

    @Test fun `fade-out ends in silence and silence is immediate`() {
        val dsp = EchoDsp(rate, 1).apply { targetGainDb = 0.0 }
        dsp.start(0)
        dsp.beginFadeOut(250)
        val s = FloatArray(rate / 2) { 0.5f }
        dsp.process(s, s.size)
        assertTrue(dsp.fadedOut)
        assertEquals(0f, s.last(), 0f)

        val d2 = EchoDsp(rate, 1).apply { targetGainDb = 0.0 }
        d2.start(0)
        d2.silence()
        val s2 = FloatArray(10) { 0.5f }
        d2.process(s2, s2.size)
        assertEquals("first sample after Pineapples is silent", 0f, s2[0], 0f)
    }

    @Test fun `gain can never exceed the normalisation ceiling`() {
        assertEquals(EchoDsp.dbToLinear(EchoDsp.MAX_GAIN_DB), EchoDsp.dbToLinear(40.0), 1e-9)
        assertEquals(0.0, EchoDsp.dbToLinear(-200.0), 0.0)
    }

    @Test fun `level meter measures peak and rms`() {
        val m = LevelMeter()
        assertNull(m.peakDb)
        val s = FloatArray(48_000) { i -> (0.5 * sin(2 * Math.PI * 440 * i / 48_000)).toFloat() }
        m.add(s, s.size)
        assertEquals(-6.02, m.peakDb!!, 0.05)
        assertEquals(-9.03, m.rmsDb!!, 0.05)
    }
}

class EchoMixTest {
    private val mix = EchoMix(masterDb = -20.0, maxDb = -8.0)

    @Test fun `master and recording add, capped at the maximum`() {
        assertEquals(-26.0, mix.gainDb(-6.0, preview = false), 1e-9)
        assertEquals(-8.0, mix.gainDb(15.0, preview = false), 1e-9)
    }

    @Test fun `mute silences playback but a preview the person asked for still plays quietly`() {
        val muted = mix.copy(muted = true)
        assertEquals(EchoDsp.SILENT_DB, muted.gainDb(-6.0, preview = false), 0.0)
        assertEquals(-36.0, muted.gainDb(-36.0, preview = true), 1e-9)
    }

    @Test fun `a preview ignores the master and is never above the maximum`() {
        assertEquals(-36.0, mix.gainDb(-36.0, preview = true), 1e-9)
        assertEquals(-8.0, mix.gainDb(0.0, preview = true), 1e-9)
    }

    @Test fun `from the wire, values can only lower volume`() {
        val m = EchoMix.fromMap(mapOf("masterDb" to 30.0, "maxDb" to 5, "fadeInMs" to 99_999))
        assertEquals(0.0, m.masterDb, 0.0)
        assertEquals(0.0, m.maxDb, 0.0)
        assertEquals(3000, m.fadeInMs)
    }

    @Test fun `clips refuse unsafe file names`() {
        assertNull(EchoClip.fromMap(mapOf("fileName" to "../../databases/velvet.db")))
        assertNull(EchoClip.fromMap(mapOf("fileName" to "a.mp3")))
        val ok = EchoClip.fromMap(mapOf("fileName" to "0123456789abcdef.m4a", "startMs" to 500, "endMs" to 100))
        assertEquals(500L, ok!!.startMs)
        assertNull("an end before the start is ignored", ok.endMs)
        assertFalse(ok.preview)
    }
}
