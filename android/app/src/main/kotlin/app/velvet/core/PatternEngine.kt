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
 * Every intermediate value of one evaluation, so diagnostics (and tests) can
 * see which branch of the algorithm produced the output.
 */
data class PatternState(
    /** Build-up progress, 0..1. */
    val buildProgress: Double,
    /** Level the build-up has reached, as a share of the limit. */
    val buildLevel: Double,
    /** Index of the current flow cycle; every cycle has its own depth and length. */
    val cycleIndex: Long,
    /** Position within the flow cycle, 0..1. */
    val cyclePhase: Double,
    val flowFactor: Double,
    val textureFactor: Double,
    /** True while a Sadistic surge is running. */
    val surge: Boolean,
    /** The pattern's request as a share of the channel's limit, 0..1. */
    val level: Double,
)

/**
 * Deterministic pattern generator. Given a [PatternSpec] and the session's
 * monotonic elapsed time it returns a requested level in 0.0..1.0, as a share
 * of the channel's limit: the runtime multiplies it by the channel's cap, so
 * the pattern keeps its full shape under any limit and can never exceed one.
 *
 * Shape (each a separate, user-chosen preference):
 *  - Build-up ([IntensityStyle]): from the starting level
 *    ([PatternSpec.targetLevel], a share of the limit) up to the full limit,
 *    over 5 minutes (Slow Build), 2.5 minutes (Medium) or 40 s (High).
 *  - Flow ([PatternFlow]): a slow cycle (35 to 90 s) that rises, falls or
 *    swells between 55% and 100% of the build level. Each cycle draws its own
 *    length and depth from the variation seed, so cycles never repeat exactly.
 *  - Texture ([Waveform]): almost none (Small), irregular swells every few
 *    seconds (Medium), or distinct pulses with rests (High).
 *  - Mode ([SessionMode]): Sadistic adds short surges to the full limit at
 *    unpredictable moments; Adaptive does not.
 *
 * The result is a request only: [SafetyController] applies the caps and the
 * device range afterwards. Time is measured from the session start, so
 * changing preferences mid-session never restarts the build-up.
 */
object PatternEngine {
    fun levelAt(spec: PatternSpec, sessionElapsedMs: Long, timing: ChannelTiming = ChannelTiming.IDENTITY): Double =
        evaluate(spec, sessionElapsedMs, timing).level

    fun evaluate(spec: PatternSpec, sessionElapsedMs: Long, timing: ChannelTiming = ChannelTiming.IDENTITY): PatternState {
        val t = sessionElapsedMs.coerceAtLeast(0) / 1000.0
        val variation = variationScale(spec.variationSeed)
        val seed = spec.variationSeed.toLong() xor (timing.salt.toLong() shl 32)

        // 1. Build-up, shared by every channel: they rise together.
        val start = spec.targetLevel.coerceIn(MIN_START, 1.0)
        val progress = smoothStep((t / buildSeconds(spec.style)).coerceIn(0.0, 1.0))
        val build = start + (1.0 - start) * progress

        // 2. Flow: cycles of varying length and depth.
        val (cycleIndex, phase) = cycleAt(t + timing.flowPhaseOffset * flowCycleSeconds(spec.style) * variation, spec, seed)
        val depth = 0.30 + 0.15 * unit(seed xor 0x632BE5ABL, cycleIndex)
        val shape = when (spec.flow) {
            PatternFlow.RISING -> phase
            PatternFlow.FALLING -> 1.0 - phase
            PatternFlow.WAVE -> 0.5 - 0.5 * cos(2 * PI * phase)
        }
        val flowFactor = 1.0 - depth + depth * shape

        // 3. Texture.
        val tv = variation * timing.texturePeriodScale
        val shift = timing.texturePhaseOffset * 2 * PI
        val texture = when (spec.waveform) {
            Waveform.STEADY -> 0.96 + 0.04 * sin(2 * PI * t / (9.0 * tv) + shift)
            Waveform.FLUCTUATING -> {
                val offset = (spec.variationSeed and 0xFF) / 255.0 * 2 * PI + shift
                val swell = 0.55 * sin(2 * PI * t / (4.3 * tv) + offset) +
                    0.45 * sin(2 * PI * t / (1.9 * tv) + 1.7 * offset)
                0.775 + 0.225 * swell
            }
            Waveform.INTENSE -> intensePulse(t, tv, timing.texturePhaseOffset, seed)
        }

        // 4. Mode.
        val surge = spec.mode == SessionMode.SADISTIC && inSurge(t, variation, seed)
        val level = if (surge) {
            // A surge goes to the full limit, keeping only a little texture.
            (0.9 + 0.1 * texture).coerceIn(0.0, 1.0)
        } else {
            (build * flowFactor * texture).coerceIn(0.0, 1.0)
        }
        return PatternState(progress, build, cycleIndex, phase, flowFactor, texture, surge, level)
    }

    /**
     * Which flow cycle [t] falls in and where. Cycle k lasts the style's cycle
     * time times a factor in 0.75..1.25 drawn for k, so the rhythm wanders.
     */
    private fun cycleAt(t: Double, spec: PatternSpec, seed: Long): Pair<Long, Double> {
        val nominal = flowCycleSeconds(spec.style) * variationScale(spec.variationSeed)
        var start = 0.0
        var k = 0L
        val target = t.coerceAtLeast(0.0)
        while (true) {
            val length = nominal * (0.75 + 0.5 * unit(seed xor 0x1B873593L, k))
            if (target < start + length || k >= MAX_CYCLES) return k to ((target - start) / length).coerceIn(0.0, 1.0)
            start += length
            k++
        }
    }

    /**
     * Pulses of irregular length: the time base is gently warped (so onsets
     * drift) and each pulse draws its own duty cycle and rest level.
     */
    private fun intensePulse(t: Double, tv: Double, phaseOffset: Double, seed: Long): Double {
        val period = 1.3 * tv
        // Warp amplitude keeps d(warped)/dt within 0.64..1.36, so time never runs backwards.
        val warpPeriod = 7.3 * tv
        val warped = t + 0.36 * warpPeriod / (2 * PI) * sin(2 * PI * t / warpPeriod)
        val position = warped / period + phaseOffset
        val index = floor(position).toLong()
        val within = position - index
        val duty = 0.30 + 0.30 * unit(seed, index)
        val rest = 0.20 + 0.25 * unit(seed xor 0x5DEECE66DL, index)
        return if (within < duty) 1.0 else rest
    }

    /** One surge of about 3 s per ~25 s window, at a varying moment. */
    private fun inSurge(t: Double, variation: Double, seed: Long): Boolean {
        val window = 25.0 * variation
        val index = floor(t / window).toLong()
        val within = t / window - index
        val start = 0.1 + 0.7 * unit(seed xor 0x2545F491L, index)
        return within >= start && within < start + 0.12
    }

    fun buildSeconds(style: IntensityStyle): Double = when (style) {
        IntensityStyle.SLOW_BUILD -> 300.0
        IntensityStyle.MEDIUM -> 150.0
        IntensityStyle.HIGH -> 40.0
    }

    private fun flowCycleSeconds(style: IntensityStyle): Double = when (style) {
        IntensityStyle.SLOW_BUILD -> 90.0
        IntensityStyle.MEDIUM -> 60.0
        IntensityStyle.HIGH -> 35.0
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

    private fun smoothStep(x: Double): Double = x * x * (3 - 2 * x)

    /** Lowest starting share accepted, so a session never begins at nothing. */
    private const val MIN_START = 0.1

    /** A 60-minute session has at most ~140 cycles; this only bounds the loop. */
    private const val MAX_CYCLES = 10_000L
}
