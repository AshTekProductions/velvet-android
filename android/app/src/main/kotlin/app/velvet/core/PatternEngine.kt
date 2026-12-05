package app.velvet.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

/**
 * How one channel's timing relates to the session pattern. Channel 0 of every
 * device uses [IDENTITY]; further channels get their own offsets from
 * [ChannelChoreography], so motors move independently instead of mirroring.
 */
data class ChannelTiming(
    /** Shift of the slow flow cycle, as a fraction of a cycle (0..1). */
    val flowPhaseOffset: Double = 0.0,
    /** Shift of the fast texture, as a fraction of its period (0..1). */
    val texturePhaseOffset: Double = 0.0,
    /** Multiplier for the texture period, so textures drift against each other. */
    val texturePeriodScale: Double = 1.0,
    /** Salt mixed into per-cycle variation, so channels vary differently. */
    val salt: Int = 0,
) {
    init {
        require(texturePeriodScale in 0.5..2.0) { "texturePeriodScale out of range" }
    }

    companion object {
        val IDENTITY = ChannelTiming()
    }
}

/**
 * Deterministic pattern generator. Given a [PatternSpec] and the session's
 * monotonic elapsed time it returns a requested level in 0.0..1.0.
 *
 * The result is a request only: [SafetyController] applies the user's caps
 * and the device range afterwards. The ramp is measured from the session
 * start, so changing preferences mid-session never restarts it.
 *
 * Pulses and surges vary in length and position from cycle to cycle (driven
 * by the variation seed), so output never settles into a predictable on/off
 * rhythm.
 */
object PatternEngine {
    fun levelAt(spec: PatternSpec, sessionElapsedMs: Long, timing: ChannelTiming = ChannelTiming.IDENTITY): Double {
        val t = sessionElapsedMs.coerceAtLeast(0) / 1000.0
        val variation = variationScale(spec.variationSeed)
        val seed = spec.variationSeed.toLong() xor (timing.salt.toLong() shl 32)

        // The build-up is shared by every channel: they rise together.
        val ramp = smoothStep((t / rampSeconds(spec.style)).coerceIn(0.0, 1.0))
        val floorFraction = if (spec.mode == SessionMode.SADISTIC) 0.5 else 0.35
        val base = spec.targetLevel * (floorFraction + (1.0 - floorFraction) * ramp)

        val cycle = flowCycleSeconds(spec.style) * variation
        val phase = frac(t / cycle + timing.flowPhaseOffset)
        val flowFactor = when (spec.flow) {
            PatternFlow.RISING -> 0.6 + 0.4 * phase
            PatternFlow.FALLING -> 1.0 - 0.4 * phase
            PatternFlow.WAVE -> 0.6 + 0.4 * (0.5 - 0.5 * cos(2 * PI * phase))
        }

        val tv = variation * timing.texturePeriodScale
        val textureShift = timing.texturePhaseOffset * 2 * PI
        val modulation = when (spec.waveform) {
            Waveform.STEADY -> 1.0 - 0.05 * (0.5 + 0.5 * sin(2 * PI * t / (8.0 * tv) + textureShift))
            Waveform.FLUCTUATING -> {
                val offset = (spec.variationSeed and 0xFF) / 255.0 * 2 * PI + textureShift
                val wobble = 0.6 * sin(2 * PI * t / (5.0 * tv) + offset) +
                    0.4 * sin(2 * PI * t / (2.3 * tv) + textureShift)
                0.8 + 0.2 * wobble
            }
            Waveform.INTENSE -> intensePulse(t, tv, timing.texturePhaseOffset, seed)
        }

        val sadisticSurge = if (spec.mode == SessionMode.SADISTIC) surge(t, variation, seed) else 1.0

        return (base * flowFactor * modulation * sadisticSurge).coerceIn(0.0, 1.0)
    }

    /**
     * Pulses of irregular length: the time base is gently warped (so onsets
     * drift) and each pulse draws its own duty cycle and rest level.
     */
    private fun intensePulse(t: Double, tv: Double, phaseOffset: Double, seed: Long): Double {
        val period = 1.2 * tv
        // Warp amplitude keeps d(warped)/dt within 0.64..1.36, so time never runs backwards.
        val warpPeriod = 7.3 * tv
        val warped = t + 0.36 * warpPeriod / (2 * PI) * sin(2 * PI * t / warpPeriod)
        val position = warped / period + phaseOffset
        val index = floor(position).toLong()
        val within = position - index
        val duty = 0.35 + 0.3 * unit(seed, index)
        val rest = 0.5 + 0.15 * unit(seed xor 0x5DEECE66DL, index)
        return if (within < duty) 1.0 else rest
    }

    /** Short surges toward the target, once per ~40 s window, at a varying moment. */
    private fun surge(t: Double, variation: Double, seed: Long): Double {
        val window = 40.0 * variation
        val index = floor(t / window).toLong()
        val within = t / window - index
        val start = 0.1 + 0.65 * unit(seed xor 0x2545F491L, index)
        return if (within >= start && within < start + 0.15) 1.15 else 1.0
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

    /** Deterministic value in 0..1 for ([seed], [index]) (SplitMix64 finaliser). */
    internal fun unit(seed: Long, index: Long): Double {
        var z = seed + index * -0x61c8864680b583ebL
        z = (z xor (z ushr 30)) * -0x40a7b892e31b1a47L
        z = (z xor (z ushr 27)) * -0x6b2fb644ecceee15L
        z = z xor (z ushr 31)
        return (z ushr 11).toDouble() / (1L shl 53).toDouble()
    }

    private fun frac(x: Double): Double = x - floor(x)

    private fun smoothStep(x: Double): Double = x * x * (3 - 2 * x)
}
