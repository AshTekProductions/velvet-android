package app.velvet.resonance

import app.velvet.resonance.dsp.AnalysisFrame
import app.velvet.resonance.dsp.MusicAnalyser
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin
import kotlin.random.Random

/**
 * Deterministic synthetic signals with known content (frequencies, onset
 * times, tempo, levels) for verifying the analysis against ground truth.
 */
object SyntheticAudio {
    const val RATE = 44_100

    fun silence(seconds: Double) = FloatArray((seconds * RATE).toInt())

    fun sine(hz: Double, seconds: Double, amplitude: Double = 0.5) =
        FloatArray((seconds * RATE).toInt()) { (amplitude * sin(2 * PI * hz * it / RATE)).toFloat() }

    fun noise(seconds: Double, amplitude: Double = 0.3, seed: Int = 7): FloatArray {
        val r = Random(seed)
        return FloatArray((seconds * RATE).toInt()) { ((r.nextDouble() * 2 - 1) * amplitude).toFloat() }
    }

    /** Adds [event] into [into] starting at [atSeconds]. */
    fun mix(into: FloatArray, event: FloatArray, atSeconds: Double) {
        val start = (atSeconds * RATE).toInt()
        for (i in event.indices) {
            val j = start + i
            if (j in into.indices) into[j] += event[i]
        }
    }

    /** Kick-like: a 55 Hz tone falling to 45 Hz with a 70 ms decay and a short click. */
    fun kick(amplitude: Double = 0.8): FloatArray {
        val n = (0.25 * RATE).toInt()
        var phase = 0.0
        return FloatArray(n) { i ->
            val t = i.toDouble() / RATE
            val f = 45 + 10 * exp(-t / 0.03)
            phase += 2 * PI * f / RATE
            val click = if (i < 40) (1 - i / 40.0) * 0.3 else 0.0
            (amplitude * (exp(-t / 0.07) * sin(phase) + click)).toFloat()
        }
    }

    /** Snare-like: 190 Hz body plus a broadband noise burst, 90 ms decay. */
    fun snare(amplitude: Double = 0.6, seed: Int = 3): FloatArray {
        val r = Random(seed)
        val n = (0.25 * RATE).toInt()
        var prev = 0.0
        return FloatArray(n) { i ->
            val t = i.toDouble() / RATE
            val white = r.nextDouble() * 2 - 1
            val bright = white - prev * 0.6 // mild high-pass tilt
            prev = white
            (amplitude * (0.45 * exp(-t / 0.05) * sin(2 * PI * 190 * t) + 0.55 * exp(-t / 0.09) * bright)).toFloat()
        }
    }

    /** Hi-hat-like: strongly high-passed noise with a 30 ms decay. */
    fun hat(amplitude: Double = 0.4, seed: Int = 5): FloatArray {
        val r = Random(seed)
        val n = (0.12 * RATE).toInt()
        var x1 = 0.0
        var x2 = 0.0
        return FloatArray(n) { i ->
            val t = i.toDouble() / RATE
            val x = r.nextDouble() * 2 - 1
            val hp = x - 2 * x1 + x2 // second difference: +12 dB/octave tilt
            x2 = x1; x1 = x
            (amplitude * 0.35 * hp * exp(-t / 0.03)).toFloat()
        }
    }

    /** A short click (2 ms decaying noise burst), used for timing tests. */
    fun click(amplitude: Double = 0.8, seed: Int = 11): FloatArray {
        val r = Random(seed)
        return FloatArray((0.03 * RATE).toInt()) { i ->
            (amplitude * (r.nextDouble() * 2 - 1) * exp(-i.toDouble() / RATE / 0.002)).toFloat()
        }
    }

    /** Events at [bpm] from [start] for [seconds]; returns the signal and onset times. */
    fun pattern(bpm: Double, seconds: Double, event: () -> FloatArray, start: Double = 0.25, length: Double = seconds + start + 0.5): Pair<FloatArray, List<Double>> {
        val out = FloatArray((length * RATE).toInt())
        val times = mutableListOf<Double>()
        var t = start
        while (t < start + seconds) {
            mix(out, event(), t)
            times += t
            t += 60.0 / bpm
        }
        return out to times
    }

    /** Runs [signal] through a fresh analyser in 1,024-sample buffers, like the audio sink does. */
    fun analyse(
        signal: FloatArray,
        startUs: Long = 0,
        mediaId: String = "t",
        sensitivity: Float = 1f,
        rate: Int = RATE,
    ): List<AnalysisFrame> {
        val a = MusicAnalyser(rate)
        a.sensitivity = sensitivity
        a.reset(startUs, mediaId)
        val frames = mutableListOf<AnalysisFrame>()
        val chunk = FloatArray(1024)
        var i = 0
        while (i < signal.size) {
            val n = minOf(1024, signal.size - i)
            System.arraycopy(signal, i, chunk, 0, n)
            a.push(chunk, n) { f -> frames += AnalysisFrame().also { it.copyFrom(f) } }
            i += n
        }
        return frames
    }

    fun seconds(f: AnalysisFrame, startUs: Long = 0) = (f.positionUs - startUs) / 1e6
}
