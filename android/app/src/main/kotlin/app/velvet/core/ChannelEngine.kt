package app.velvet.core

import kotlin.math.exp
import kotlin.math.min

/**
 * How quickly output may move between levels. Smoothing applies only to the
 * session pattern: stops never pass through it, and safety caps clamp its
 * output immediately.
 */
enum class TransitionStyle(
    /** Fastest rise, in full-scale units per second. */
    val maxRisePerSecond: Double,
    /** Fastest fall, in full-scale units per second. */
    val maxFallPerSecond: Double,
    /** Easing time constant; larger is softer. */
    val timeConstantMs: Double,
) {
    /** Every change is applied at once (the behaviour before 1.3). */
    INSTANT(Double.POSITIVE_INFINITY, Double.POSITIVE_INFINITY, 0.0),
    GENTLE(1.0, 1.5, 250.0),
    SMOOTH(0.5, 0.8, 600.0),
    FLOWING(0.25, 0.4, 1_200.0),
    ;

    companion object {
        val DEFAULT = SMOOTH
    }
}

/**
 * Per-channel transition smoothing. Each channel eases toward its own target
 * with bounded rate, so no tick can move a channel by more than
 * `max(rise, fall) * MAX_STEP_MS / 1000` of full scale.
 *
 * Reusable for any number of channels; holds no device or session knowledge.
 */
class TransitionShaper(channelCount: Int, var style: TransitionStyle = TransitionStyle.DEFAULT) {
    private val levels = DoubleArray(channelCount)

    val channelCount: Int get() = levels.size

    /** Current shaped levels (copy). */
    fun levels(): DoubleArray = levels.copyOf()

    fun reset() = levels.fill(0.0)

    /**
     * Move every channel toward [targets] (0..1) over [elapsedMs]. Large gaps
     * (e.g. a delayed tick) are treated as [MAX_STEP_MS], so a late tick can
     * never cause a jump.
     */
    fun advance(targets: DoubleArray, elapsedMs: Long): DoubleArray {
        require(targets.size == levels.size) { "target count mismatch" }
        val dtMs = elapsedMs.coerceIn(0, MAX_STEP_MS).toDouble()
        for (i in levels.indices) {
            val target = targets[i].let { if (it.isNaN()) 0.0 else it.coerceIn(0.0, 1.0) }
            if (style == TransitionStyle.INSTANT) {
                levels[i] = target
                continue
            }
            val current = levels[i]
            val eased = (target - current) * (1.0 - exp(-dtMs / style.timeConstantMs))
            val maxUp = style.maxRisePerSecond * dtMs / 1000.0
            val maxDown = style.maxFallPerSecond * dtMs / 1000.0
            levels[i] = (current + eased.coerceIn(-maxDown, maxUp)).coerceIn(0.0, 1.0)
        }
        return levels.copyOf()
    }

    /** Never hold a level above a (possibly just lowered) cap. */
    fun limitTo(caps: DoubleArray) {
        for (i in levels.indices) levels[i] = min(levels[i], caps.getOrElse(i) { 0.0 })
    }

    companion object {
        /** Longest interval one [advance] call may integrate. */
        const val MAX_STEP_MS = 500L
    }
}

/**
 * How the channels of one device move relative to each other. Channel 0
 * follows the session pattern exactly; every further channel follows the same
 * build-up but with its flow cycle offset, so its rises begin while the
 * previous channel is still high (overlapping transitions), and with its own
 * texture period and pulse variation, so no channel simply duplicates another.
 *
 * Deterministic for a given seed, and defined for any channel count, so a
 * future device with more channels needs no change here.
 */
class ChannelChoreography private constructor(val timings: List<ChannelTiming>) {
    fun levelsAt(spec: PatternSpec, elapsedMs: Long): DoubleArray =
        DoubleArray(timings.size) { PatternEngine.levelAt(spec, elapsedMs, timings[it]) }

    companion object {
        fun forChannels(count: Int, seed: Int): ChannelChoreography {
            require(count in 1..MAX_ACTUATOR_CHANNELS) { "bad channel count" }
            val s = seed.toLong() * 0x9E3779B1L
            return ChannelChoreography(
                List(count) { k ->
                    if (k == 0) {
                        ChannelTiming.IDENTITY
                    } else {
                        ChannelTiming(
                            // 0.18..0.32 of a cycle per step: following, overlapping.
                            flowPhaseOffset = (k * (0.18 + 0.14 * PatternEngine.unit(s, 3L * k))) % 1.0,
                            texturePhaseOffset = PatternEngine.unit(s, 3L * k + 1),
                            // Non-integer ratio, so textures keep drifting apart.
                            texturePeriodScale = 1.17 + 0.2 * PatternEngine.unit(s, 3L * k + 2),
                            salt = k,
                        )
                    }
                },
            )
        }
    }
}
