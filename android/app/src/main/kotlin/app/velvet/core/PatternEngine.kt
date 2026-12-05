package app.velvet.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Deterministic pattern generator. Given a [PatternSpec] and the session's
 * monotonic elapsed time it returns a requested level in 0.0..1.0.
 *
 * The result is a request only: [SafetyController.clampLevel] applies the
 * user's cap and the device range afterwards. The ramp is measured from the
 * session start, so changing preferences mid-session never restarts it.
 */
object PatternEngine {
    fun levelAt(spec: PatternSpec, sessionElapsedMs: Long): Double {
        val t = sessionElapsedMs.coerceAtLeast(0) / 1000.0
        val variation = variationScale(spec.variationSeed)

        val ramp = smoothStep((t / rampSeconds(spec.style)).coerceIn(0.0, 1.0))
        val floorFraction = if (spec.mode == SessionMode.SADISTIC) 0.5 else 0.35
        val base = spec.targetLevel * (floorFraction + (1.0 - floorFraction) * ramp)

        val cycle = flowCycleSeconds(spec.style) * variation
        val phase = (t / cycle) % 1.0
        val flowFactor = when (spec.flow) {
            PatternFlow.RISING -> 0.6 + 0.4 * phase
            PatternFlow.FALLING -> 1.0 - 0.4 * phase
            PatternFlow.WAVE -> 0.6 + 0.4 * (0.5 - 0.5 * cos(2 * PI * phase))
        }

        val modulation = when (spec.waveform) {
            Waveform.STEADY -> 1.0 - 0.05 * (0.5 + 0.5 * sin(2 * PI * t / (8.0 * variation)))
            Waveform.FLUCTUATING -> {
                val offset = (spec.variationSeed and 0xFF) / 255.0 * 2 * PI
                val wobble = 0.6 * sin(2 * PI * t / (5.0 * variation) + offset) +
                    0.4 * sin(2 * PI * t / (2.3 * variation))
                0.8 + 0.2 * wobble
            }
            Waveform.INTENSE -> {
                val pulsePhase = (t / (1.2 * variation)) % 1.0
                if (pulsePhase < 0.5) 1.0 else 0.55
            }
        }

        val sadisticSurge = if (spec.mode == SessionMode.SADISTIC) {
            // Short surges toward the target every ~40 s.
            val surgePhase = (t / (40.0 * variation)) % 1.0
            if (surgePhase > 0.85) 1.15 else 1.0
        } else {
            1.0
        }

        return (base * flowFactor * modulation * sadisticSurge).coerceIn(0.0, 1.0)
    }

    private fun rampSeconds(style: IntensityStyle): Double = when (style) {
        IntensityStyle.SLOW_BUILD -> 600.0
        IntensityStyle.MEDIUM -> 240.0
        IntensityStyle.HIGH -> 45.0
    }

    private fun flowCycleSeconds(style: IntensityStyle): Double = when (style) {
        IntensityStyle.SLOW_BUILD -> 240.0
        IntensityStyle.MEDIUM -> 150.0
        IntensityStyle.HIGH -> 90.0
    }

    /** Maps a seed to a period multiplier in 0.85..1.15. */
    private fun variationScale(seed: Int): Double {
        var x = seed.toLong() and 0xFFFFFFFFL
        x = (x xor (x ushr 16)) * 0x45d9f3bL and 0xFFFFFFFFL
        x = x xor (x ushr 16)
        return 0.85 + 0.3 * ((x and 0xFFFF) / 65535.0)
    }

    private fun smoothStep(x: Double): Double = x * x * (3 - 2 * x)
}
