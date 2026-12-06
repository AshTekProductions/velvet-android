package app.velvet.resonance

import app.velvet.resonance.dsp.AnalysisFrame
import app.velvet.resonance.dsp.Equaliser
import app.velvet.resonance.dsp.EqualiserSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt

class ResonanceComponentsTest {
    // ---- Equaliser ----

    private fun gains(vararg g: Float) = EqualiserSettings(true, g.toList())

    private fun rmsDbAfter(eq: Equaliser, hz: Double): Double {
        val n = 44_100
        val x = FloatArray(n * 2) { (0.25 * sin(2 * PI * hz * (it / 2) / n)).toFloat() } // stereo, same both sides
        eq.process(x, x.size)
        var s = 0.0
        for (i in x.size / 2 until x.size) s += x[i] * x[i].toDouble()
        return 10 * log10(s / (x.size / 2)) - 10 * log10(0.25 * 0.25 / 2)
    }

    @Test fun `a flat or disabled equaliser leaves samples untouched`() {
        val eq = Equaliser().apply { configure(44_100, 2, EqualiserSettings.FLAT) }
        val x = FloatArray(1_000) { sin(it * 0.1f) * 0.3f }
        val copy = x.copyOf()
        eq.process(x, x.size)
        assertTrue(x.contentEquals(copy))
        eq.configure(44_100, 2, EqualiserSettings(false, listOf(6f, 6f, 6f, 6f, 6f, 6f)))
        assertTrue(eq.isFlat)
    }

    @Test fun `a boost lifts its band relative to the others and never clips`() {
        val eq = Equaliser().apply { configure(44_100, 2, gains(0f, 0f, 0f, 9f, 0f, 0f)) }
        val atBand = rmsDbAfter(eq, 1_400.0)
        eq.resetState()
        val far = rmsDbAfter(eq, 100.0)
        // Pre-gain of −9 dB keeps headroom: the band ends near 0 dB, the rest near −9 dB.
        assertEquals(0.0, atBand, 0.8)
        assertEquals(-9.0, far, 1.0)
        assertEquals(0f, eq.responseDb(1_400f), 0.5f)

        val loud = FloatArray(4_000) { if (it % 2 == 0) 0.99f else -0.99f }
        eq.process(loud, loud.size)
        assertTrue(loud.all { abs(it) <= 1f })
    }

    @Test fun `shelves act on the extremes`() {
        val eq = Equaliser().apply { configure(48_000, 1, gains(-8f, 0f, 0f, 0f, 0f, 0f)) }
        assertTrue(eq.responseDb(30f) < -6f)
        assertEquals(0f, eq.responseDb(3_000f), 0.5f)
        eq.configure(48_000, 1, gains(0f, 0f, 0f, 0f, 0f, 6f))
        assertTrue(eq.responseDb(16_000f) > -1f)
        assertTrue(eq.responseDb(200f) < -5f)
    }

    @Test fun `gains are clamped to twelve decibels`() {
        assertEquals(12f, EqualiserSettings(true, listOf(40f, 0f, 0f, 0f, 0f, -40f)).effectiveGains()[0])
        assertEquals(-12f, EqualiserSettings(true, listOf(40f, 0f, 0f, 0f, 0f, -40f)).effectiveGains()[5])
    }

    // ---- Analysis hub (playback alignment) ----

    private fun frame(id: String, ms: Long, onset: Boolean = false) = AnalysisFrame().apply {
        mediaId = id
        positionUs = ms * 1000
        this.onset = onset
        levelDb = -ms.toFloat()
    }

    @Test fun `the hub returns the frame being heard, not the newest analysed`() {
        val hub = AnalysisHub(64)
        for (ms in 0L..1_000L step 12) hub.commit(frame("a", ms))
        val out = AnalysisFrame()
        assertTrue(hub.frameAt("a", 400_000, out))
        assertTrue(out.positionUs in 388_000..400_000)
        assertFalse("other tracks never match", hub.frameAt("b", 400_000, out))
    }

    @Test fun `transient flags between two reads are not lost`() {
        val hub = AnalysisHub(64)
        for (ms in 0L..600L step 12) hub.commit(frame("a", ms, onset = ms == 108L))
        val out = AnalysisFrame()
        hub.frameAt("a", 90_000, out)
        assertFalse(out.onset)
        hub.frameAt("a", 130_000, out)
        assertTrue("onset at 108 ms reported with the 120 ms frame", out.onset)
        hub.frameAt("a", 160_000, out)
        assertFalse("and only once", out.onset)
    }

    @Test fun `stale frames are refused and track changes discard old analysis`() {
        val hub = AnalysisHub(64)
        for (ms in 0L..200L step 12) hub.commit(frame("a", ms))
        val out = AnalysisFrame()
        assertFalse("nothing near 2 s", hub.frameAt("a", 2_000_000, out))
        hub.commit(frame("b", 0))
        hub.discardExcept("b")
        assertEquals(1, hub.size())
        assertFalse(hub.frameAt("a", 100_000, out))
        hub.discardExcept(null)
        assertEquals(0, hub.size())
    }

    // ---- Resume state ----

    private val item = QueueItem("42", "content://com.android.externalstorage.documents/tree/x/document/y", "Song", "Artist", null, null, 180_000)

    @Test fun `resume state round-trips`() {
        val s = ResumeState(listOf(item), 0, 61_000, true, 2, 0.6f, true, EqualiserSettings(true, listOf(1f, 2f, 3f, -1f, -2f, 0f)), 1.4f)
        val back = ResumeState.decode(s.encode())!!
        assertEquals(s.copy(volume = back.volume, sensitivity = back.sensitivity), back)
        assertEquals(0.6f, back.volume, 1e-6f)
        assertTrue(back.muted)
    }

    @Test fun `resume state rejects anything that is not a local content URI`() {
        val json = """{"v":1,"queue":[{"id":"1","uri":"https://example.com/a.mp3","title":"x"},{"id":"2","uri":"file:///sdcard/a.mp3","title":"y"}],"index":0}"""
        assertEquals(0, ResumeState.decode(json.toByteArray())!!.queue.size)
    }

    @Test fun `corrupt or foreign resume data is ignored`() {
        assertNull(ResumeState.decode("not json".toByteArray()))
        assertNull(ResumeState.decode("""{"v":99}""".toByteArray()))
        val clamped = ResumeState.decode("""{"v":1,"queue":[],"index":7,"volume":9,"repeat":5,"sensitivity":-3}""".toByteArray())!!
        assertEquals(0, clamped.index)
        assertEquals(1f, clamped.volume)
        assertEquals(2, clamped.repeatMode)
        assertEquals(0.5f, clamped.sensitivity)
    }

    // ---- Library helpers ----

    @Test fun `supported formats are recognised by extension or type`() {
        for (name in listOf("a.mp3", "b.FLAC", "c.wav", "d.m4a", "e.aac", "f.ogg", "g.opus", "h.oga")) {
            assertTrue(name, ResonanceLibrary.isSupportedAudio(name, ""))
        }
        assertTrue(ResonanceLibrary.isSupportedAudio("track", "audio/flac"))
        assertFalse(ResonanceLibrary.isSupportedAudio("clip.mp4", "video/mp4"))
        assertFalse(ResonanceLibrary.isSupportedAudio("notes.txt", "text/plain"))
        assertFalse(ResonanceLibrary.isSupportedAudio("song.mid", "audio/midi"))
        assertFalse(ResonanceLibrary.isSupportedAudio("voice.amr", "audio/amr"))
    }

    @Test fun `track numbers are read from tag forms`() {
        assertEquals(3, ResonanceLibrary.leadingNumber("3/12"))
        assertEquals(7, ResonanceLibrary.leadingNumber(" 07 "))
        assertNull(ResonanceLibrary.leadingNumber("A1"))
        assertNull(ResonanceLibrary.leadingNumber(null))
    }

    @Suppress("unused")
    private fun rms(x: FloatArray) = sqrt(x.sumOf { it.toDouble() * it } / x.size)
}
