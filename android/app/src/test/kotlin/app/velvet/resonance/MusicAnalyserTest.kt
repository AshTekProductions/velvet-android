package app.velvet.resonance

import app.velvet.resonance.SyntheticAudio.RATE
import app.velvet.resonance.SyntheticAudio.analyse
import app.velvet.resonance.SyntheticAudio.mix
import app.velvet.resonance.SyntheticAudio.pattern
import app.velvet.resonance.SyntheticAudio.seconds
import app.velvet.resonance.dsp.AnalysisFrame
import app.velvet.resonance.dsp.RealFft
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin

/**
 * Analysis accuracy against synthetic fixtures with known ground truth.
 * The tolerances here are the documented accuracy (docs/RESONANCE.md); they
 * hold for these clean signals, not for every mixed recording.
 */
class MusicAnalyserTest {
    /** One STFT hop at 44.1 kHz (512 samples). */
    private val hopSec = 512.0 / RATE

    private fun onsetTimes(frames: List<AnalysisFrame>, pick: (AnalysisFrame) -> Boolean) =
        frames.filter(pick).map { seconds(it) }

    /** For each expected time, the error of the nearest detection (or null if none within 50 ms). */
    private fun match(expected: List<Double>, detected: List<Double>): List<Double?> =
        expected.map { e -> detected.minByOrNull { abs(it - e) }?.let { it - e }?.takeIf { abs(it) <= 0.05 } }

    @Test fun `fft reads a full-scale sine as amplitude one in its bin`() {
        val fft = RealFft(2048)
        val k = 93 // exactly on a bin
        val x = FloatArray(2048) { sin(2 * PI * k * it / 2048).toFloat() }
        val out = FloatArray(1025)
        fft.magnitudes(x, out)
        assertEquals(1f, out[k], 0.02f)
        assertTrue(out[k + 5] < 0.01f)
    }

    @Test fun `a 1 kHz sine is placed in the mid band with the right level and centroid`() {
        val frames = analyse(SyntheticAudio.sine(1_000.0, 2.0, 0.5)).drop(40)
        val f = frames.last()
        assertEquals("RMS of a 0.5 sine is -9 dBFS", -9.03f, f.levelDb, 0.3f)
        assertEquals(1_000f, f.centroidHz, 60f)
        assertTrue("tonal: ${f.flatness}", f.flatness < 0.05f)
        assertTrue("mid ${f.mid} > bass ${f.bass}", f.mid > f.bass + 0.3f)
        val peakBand = f.spectrum.indices.maxBy { f.spectrum[it] }
        val bandHz = 30.0 * Math.pow(16_000.0 / 30.0, (peakBand + 0.5) / f.spectrum.size)
        assertEquals(1_000.0, bandHz, 150.0)
    }

    @Test fun `a 60 Hz tone is bass, steady and harmonic`() {
        val f = analyse(SyntheticAudio.sine(60.0, 3.0, 0.5)).last()
        assertTrue("bass ${f.bass} mid ${f.mid}", f.bass > 0.8f && f.mid < 0.5f)
        assertTrue("sustained ${f.sustained}", f.sustained > 0.4f)
        assertTrue("percussiveness ${f.percussiveness}", f.percussiveness < 0.2f)
        // After its start, a steady tone has no transients.
        assertTrue(analyse(SyntheticAudio.sine(60.0, 3.0, 0.5)).filter { seconds(it) > 0.3 }.none { it.kickOnset || it.onset })
    }

    @Test fun `white noise is flat and reaches the treble band`() {
        val f = analyse(SyntheticAudio.noise(2.0)).last()
        assertTrue("flatness ${f.flatness}", f.flatness > 0.5f)
        assertTrue("treble ${f.treble}", f.treble > 0.6f)
        assertTrue("centroid ${f.centroidHz}", f.centroidHz > 5_000f)
    }

    @Test fun `click onsets are found and timestamped within one hop`() {
        val (signal, times) = pattern(120.0, 10.0, { SyntheticAudio.click() })
        val detected = onsetTimes(analyse(signal)) { it.onset }
        val errors = match(times, detected)
        val found = errors.filterNotNull()
        assertTrue("recall ${found.size}/${times.size}", found.size >= times.size * 0.95)
        assertTrue("false detections: ${detected.size - found.size}", detected.size - found.size <= 1)
        val worst = found.maxOf { abs(it) }
        println("click onset timing: mean ${"%.1f".format(found.average() * 1000)} ms, worst ${"%.1f".format(worst * 1000)} ms")
        assertTrue("worst error ${worst * 1000} ms", worst <= hopSec * 1.5)
    }

    @Test fun `timestamps follow the item timeline after a seek`() {
        val signal = SyntheticAudio.silence(1.5)
        mix(signal, SyntheticAudio.click(), 0.5)
        val start = 93_000_000L // the stream restarted at 1:33 after a seek
        val detected = analyse(signal, startUs = start).filter { it.onset }
        assertEquals(1, detected.size)
        assertEquals(93.5, detected[0].positionUs / 1e6, hopSec * 1.5)
    }

    @Test fun `steady clicks give the tempo within two BPM`() {
        for (bpm in listOf(90.0, 120.0, 140.0)) {
            val (signal, _) = pattern(bpm, 14.0, { SyntheticAudio.click() })
            val last = analyse(signal).last { it.tempoBpm > 0f }
            println("tempo $bpm → ${"%.1f".format(last.tempoBpm)} (confidence ${"%.2f".format(last.tempoConfidence)})")
            assertEquals("at $bpm", bpm, last.tempoBpm.toDouble(), 2.0)
        }
    }

    @Test fun `a tempo change is reported once and followed`() {
        val (a, _) = pattern(100.0, 12.0, { SyntheticAudio.click() }, start = 0.25, length = 12.25)
        val (b, _) = pattern(132.0, 14.0, { SyntheticAudio.click() }, start = 0.0)
        val frames = analyse(a + b)
        val changes = frames.filter { it.tempoChanged }
        assertEquals("changes at ${changes.map { seconds(it) }}", 1, changes.size)
        val at = seconds(changes[0])
        println("tempo change 100→132 BPM at 12.25 s reported at ${"%.1f".format(at)} s")
        assertTrue("reported at $at", at in 12.25..20.0)
        assertEquals(132.0, frames.last().tempoBpm.toDouble(), 2.5)
    }

    @Test fun `kick, snare and hi-hat patterns trigger their own detectors`() {
        val kicks = pattern(100.0, 10.0, { SyntheticAudio.kick() })
        val snares = pattern(100.0, 10.0, { SyntheticAudio.snare() })
        val hats = pattern(100.0, 10.0, { SyntheticAudio.hat() })
        fun rates(sig: FloatArray, times: List<Double>): Triple<Double, Double, Double> {
            val f = analyse(sig)
            val n = times.size.toDouble()
            return Triple(
                match(times, onsetTimes(f) { it.kickOnset }).count { it != null } / n,
                match(times, onsetTimes(f) { it.snareOnset }).count { it != null } / n,
                match(times, onsetTimes(f) { it.cymbalOnset }).count { it != null } / n,
            )
        }
        val k = rates(kicks.first, kicks.second)
        val s = rates(snares.first, snares.second)
        val h = rates(hats.first, hats.second)
        println("detection rates (kick, snare, cymbal) — kicks $k, snares $s, hats $h")
        assertTrue("kick recall $k", k.first >= 0.9)
        assertTrue("kicks are not snares $k", k.second <= 0.2)
        assertTrue("kicks are not cymbals $k", k.third <= 0.2)
        assertTrue("snare recall $s", s.second >= 0.9)
        assertTrue("snares are not kicks $s", s.first <= 0.2)
        assertTrue("hat recall $h", h.third >= 0.9)
        assertTrue("hats are not kicks or snares $h", h.first <= 0.1 && h.second <= 0.2)
    }

    @Test fun `a mixed drum loop separates kick, snare and hats`() {
        // Kick on beats 1 and 3, snare on 2 and 4, hats on every eighth note, 110 BPM.
        val beat = 60.0 / 110
        val total = 12.0
        val signal = FloatArray(((total + 1) * RATE).toInt())
        val kickTimes = mutableListOf<Double>()
        val snareTimes = mutableListOf<Double>()
        var t = 0.3
        var n = 0
        while (t < total) {
            if (n % 2 == 0) { mix(signal, SyntheticAudio.kick(), t); kickTimes += t } else { mix(signal, SyntheticAudio.snare(seed = n), t); snareTimes += t }
            mix(signal, SyntheticAudio.hat(0.25, seed = n * 2), t)
            mix(signal, SyntheticAudio.hat(0.25, seed = n * 2 + 1), t + beat / 2)
            t += beat
            n++
        }
        val frames = analyse(signal)
        val kickHits = match(kickTimes, onsetTimes(frames) { it.kickOnset }).count { it != null }.toDouble() / kickTimes.size
        val snareHits = match(snareTimes, onsetTimes(frames) { it.snareOnset }).count { it != null }.toDouble() / snareTimes.size
        val kickFalse = match(snareTimes, onsetTimes(frames) { it.kickOnset }).count { it != null }.toDouble() / snareTimes.size
        println("drum loop: kick recall ${"%.2f".format(kickHits)}, snare recall ${"%.2f".format(snareHits)}, kick on snare beats ${"%.2f".format(kickFalse)}, tempo ${"%.1f".format(frames.last().tempoBpm)}")
        assertTrue("kick recall $kickHits", kickHits >= 0.85)
        assertTrue("snare recall $snareHits", snareHits >= 0.75)
        assertTrue("kick false rate $kickFalse", kickFalse <= 0.2)
        val bpm = frames.last().tempoBpm.toDouble()
        assertTrue("tempo $bpm (110 or a multiple)", abs(bpm - 110) < 3 || abs(bpm - 220) < 5)
    }

    @Test fun `drums are still separated over a sustained chord and background noise`() {
        val beat = 60.0 / 96
        val total = 14.0
        val n = ((total + 1) * RATE).toInt()
        // A minor triad (A3, C4, E4) held throughout, plus a faint noise floor.
        val signal = FloatArray(n) { i ->
            val t = i.toDouble() / RATE
            (0.12 * (sin(2 * PI * 220.0 * t) + sin(2 * PI * 261.63 * t) + sin(2 * PI * 329.63 * t))).toFloat()
        }
        val bed = SyntheticAudio.noise(total + 1, 0.01, seed = 21)
        for (i in signal.indices) signal[i] += bed[i]
        val kickTimes = mutableListOf<Double>()
        val snareTimes = mutableListOf<Double>()
        val hatTimes = mutableListOf<Double>()
        var t = 0.5
        var k = 0
        while (t < total) {
            if (k % 2 == 0) { mix(signal, SyntheticAudio.kick(0.6), t); kickTimes += t } else { mix(signal, SyntheticAudio.snare(0.45, seed = k), t); snareTimes += t }
            mix(signal, SyntheticAudio.hat(0.2, seed = 100 + k), t + beat / 2)
            hatTimes += t + beat / 2
            t += beat
            k++
        }
        val frames = analyse(signal)
        fun recall(times: List<Double>, pick: (AnalysisFrame) -> Boolean) =
            match(times, onsetTimes(frames, pick)).count { it != null }.toDouble() / times.size
        val kick = recall(kickTimes) { it.kickOnset }
        val snare = recall(snareTimes) { it.snareOnset }
        val hat = recall(hatTimes) { it.cymbalOnset }
        val falseKicks = recall(snareTimes + hatTimes) { it.kickOnset }
        val held = frames.filter { seconds(it) > 3 }
        val sustained = held.map { it.sustained }.average()
        println("drums over a chord: kick %.2f, snare %.2f, off-beat hats %.2f, false kicks %.2f, mean sustained %.2f, tempo %.1f".format(kick, snare, hat, falseKicks, sustained, frames.last().tempoBpm))
        assertTrue("kick $kick", kick >= 0.85)
        assertTrue("snare $snare", snare >= 0.75)
        assertTrue("hats $hat", hat >= 0.75)
        assertTrue("false kicks $falseKicks", falseKicks <= 0.1)
        assertTrue("the chord reads as sustained: $sustained", sustained > 0.3)
        val bpm = frames.last().tempoBpm.toDouble()
        assertTrue("tempo $bpm (96 or a multiple)", abs(bpm - 96) < 3 || abs(bpm - 192) < 5)
    }

    @Test fun `quiet passages and sudden changes are detected`() {
        val quiet = SyntheticAudio.sine(440.0, 4.0, 0.003) // about -53 dBFS
        val loud = SyntheticAudio.sine(440.0, 3.0, 0.5)
        val frames = analyse(quiet + loud)
        assertTrue(frames.filter { seconds(it) in 1.0..3.5 }.all { it.quiet })
        assertTrue(frames.filter { seconds(it) in 5.5..6.8 }.none { it.quiet })
        val changes = frames.filter { it.suddenChange }
        assertEquals(1, changes.size)
        assertEquals(4.0, seconds(changes[0]), 0.3)
        assertTrue(changes[0].levelChangeDb > 6f)
    }

    @Test fun `dynamic range reflects the spread of levels`() {
        val steady = analyse(SyntheticAudio.sine(440.0, 8.0, 0.4)).last().dynamicRangeDb
        val varied = analyse(
            SyntheticAudio.sine(440.0, 3.0, 0.02) + SyntheticAudio.sine(440.0, 3.0, 0.5) + SyntheticAudio.sine(440.0, 3.0, 0.05),
        ).last().dynamicRangeDb
        assertTrue("steady $steady", steady < 1.5f)
        assertTrue("varied $varied", varied > 15f)
    }

    @Test fun `crest factor separates a sine from clicks`() {
        val sine = analyse(SyntheticAudio.sine(440.0, 2.0, 0.5)).last().crestDb
        val clicks = analyse(pattern(120.0, 2.0, { SyntheticAudio.click() }).first).last().crestDb
        assertEquals("sine crest is 3 dB", 3f, sine, 0.5f)
        assertTrue("clicks crest $clicks", clicks > 15f)
    }

    @Test fun `silence produces no transients and no tempo`() {
        val frames = analyse(SyntheticAudio.silence(10.0))
        assertTrue(frames.none { it.onset || it.kickOnset || it.snareOnset || it.cymbalOnset })
        assertTrue(frames.all { it.tempoBpm == 0f && it.quiet })
    }

    @Test fun `lower sensitivity never finds more onsets`() {
        val signal = SyntheticAudio.noise(6.0, 0.05).also { mix(it, pattern(120.0, 5.0, { SyntheticAudio.click(0.15) }).first, 0.0) }
        val low = analyse(signal, sensitivity = 0.5f).count { it.onset }
        val high = analyse(signal, sensitivity = 2f).count { it.onset }
        assertTrue("low $low high $high", low <= high)
    }

    @Test fun `a 96 kHz stream keeps the same time resolution`() {
        val rate = 96_000
        val signal = FloatArray(rate * 2)
        val click = SyntheticAudio.click()
        val at = rate // 1.0 s
        for (i in click.indices) signal[at + i * rate / RATE] += click[i]
        val detected = analyse(signal, rate = rate).filter { it.onset }
        assertEquals(1, detected.size)
        assertEquals(1.0, detected[0].positionUs / 1e6, 0.02)
    }

    @Test fun `analysis is fast enough for real time`() {
        val signal = SyntheticAudio.noise(60.0)
        analyse(SyntheticAudio.noise(5.0)) // warm up the JIT
        val t0 = System.nanoTime()
        analyse(signal)
        val ms = (System.nanoTime() - t0) / 1e6
        println("analysed 60 s of audio in ${"%.0f".format(ms)} ms on this machine (${"%.1f".format(60_000 / ms)}× real time)")
        assertTrue("took $ms ms", ms < 6_000)
    }

    @Suppress("unused")
    private fun db(x: Double) = 20 * log10(x)
}
