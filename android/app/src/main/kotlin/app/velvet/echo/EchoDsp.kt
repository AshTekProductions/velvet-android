package app.velvet.echo

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Echo's signal chain for one clip, pure arithmetic so it is tested on the JVM:
 *
 *   samples × smoothed gain × fade envelope → peak limiter → output
 *
 * - Gain changes are ramped over [GAIN_SMOOTH_MS], so a volume change is never
 *   a jump.
 * - The fade envelope rises over fade-in at the start and falls over fade-out
 *   when [beginFadeOut] is called; [silence] ends output at once (Pineapples).
 * - The limiter holds peaks at [LIMIT] (−1 dBFS) with instant attack and a
 *   smooth release, so no recording can clip or startle.
 * - Gain is clamped to at most 0 dB plus normalisation ([MAX_GAIN_DB]): nothing
 *   here can make a recording louder than the person chose.
 *
 * Interleaved float samples in −1..1. Not thread-safe; the target gain is set
 * through a volatile field by the owner.
 */
class EchoDsp(private val sampleRate: Int, private val channels: Int) {
    @Volatile var targetGainDb: Double = SILENT_DB
    @Volatile var limiterEnabled: Boolean = true

    private var gain = 0.0 // linear, smoothed
    private val gainStep = 1.0 - exp(-1.0 / (sampleRate * GAIN_SMOOTH_MS / 1000.0))
    private var envelope = 0.0
    private var envelopeStep = 1.0
    private var fadingOut = false
    private var silenced = false
    private var limiterGain = 1.0
    private val releaseStep = 1.0 - exp(-1.0 / (sampleRate * LIMITER_RELEASE_MS / 1000.0))

    /** Linear gain currently applied (for diagnostics). */
    val appliedGain: Double get() = gain * envelope * limiterGain

    val fadedOut: Boolean get() = silenced || (fadingOut && envelope <= 0.0)

    fun start(fadeInMs: Int) {
        silenced = false
        fadingOut = false
        envelope = if (fadeInMs <= 0) 1.0 else 0.0
        envelopeStep = if (fadeInMs <= 0) 1.0 else 1.0 / (sampleRate * fadeInMs / 1000.0)
        // Start from the target, not from a previous clip's level, so a clip
        // never opens louder than intended.
        gain = dbToLinear(targetGainDb)
        limiterGain = 1.0
    }

    fun beginFadeOut(fadeOutMs: Int) {
        if (fadeOutMs <= 0) return silence()
        fadingOut = true
        envelopeStep = max(envelope, 1e-6) / (sampleRate * fadeOutMs / 1000.0)
    }

    /** Immediate silence: Pineapples and headphone disconnects never wait. */
    fun silence() {
        silenced = true
        envelope = 0.0
    }

    fun process(samples: FloatArray, count: Int) {
        val target = dbToLinear(targetGainDb)
        var i = 0
        while (i < count) {
            gain += (target - gain) * gainStep
            if (silenced) {
                envelope = 0.0
            } else if (fadingOut) {
                envelope = max(0.0, envelope - envelopeStep)
            } else if (envelope < 1.0) {
                envelope = min(1.0, envelope + envelopeStep)
            }
            val g = gain * envelope
            // One frame at a time so every channel gets the same gain.
            var peak = 0.0
            for (c in 0 until channels) {
                if (i + c < count) peak = max(peak, abs(samples[i + c] * g))
            }
            if (limiterEnabled) {
                // Release smoothly towards unity, but never past what this frame allows.
                limiterGain += (1.0 - limiterGain) * releaseStep
                if (peak * limiterGain > LIMIT) limiterGain = LIMIT / peak
            } else {
                limiterGain = 1.0
            }
            val total = (g * limiterGain).toFloat()
            for (c in 0 until channels) {
                if (i + c < count) {
                    val v = samples[i + c] * total
                    // Hard safety clip as the final guard either way.
                    samples[i + c] = if (v > 1f) 1f else if (v < -1f) -1f else v
                }
            }
            i += channels
        }
    }

    companion object {
        const val SILENT_DB = -120.0
        const val MAX_GAIN_DB = 12.0
        const val GAIN_SMOOTH_MS = 60.0
        const val LIMITER_RELEASE_MS = 120.0
        val LIMIT = dbToLinear(-1.0)

        fun dbToLinear(db: Double): Double =
            if (db <= SILENT_DB) 0.0 else 10.0.pow(min(db, MAX_GAIN_DB) / 20.0)
    }
}

/** Peak and RMS of a decoded recording, measured once on import. */
class LevelMeter {
    private var peak = 0.0
    private var sumSquares = 0.0
    private var count = 0L

    fun add(samples: FloatArray, n: Int) {
        for (i in 0 until n) {
            val v = samples[i].toDouble()
            peak = max(peak, abs(v))
            sumSquares += v * v
        }
        count += n
    }

    val peakDb: Double? get() = if (count == 0L || peak <= 0.0) null else 20 * kotlin.math.log10(peak)
    val rmsDb: Double? get() =
        if (count == 0L || sumSquares <= 0.0) null else 10 * kotlin.math.log10(sumSquares / count)
}
