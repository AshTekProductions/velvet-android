package app.velvet.core

import kotlin.math.floor
import kotlin.math.min

/**
 * Independent safety rules. Pure and stateless so it can be reasoned about and
 * tested in isolation. It has no knowledge of the UI, preferences, learning,
 * persona or history: callers pass in facts and receive decisions.
 *
 * Every output level produced anywhere in Velvet passes through [clampLevel]
 * before it can reach a device adapter.
 */
object SafetyController {
    /** Hard maximum continuous session duration: 60 minutes. Not configurable. */
    const val ABSOLUTE_MAX_SESSION_MS: Long = 60L * 60L * 1000L

    /** Sessions end, and cannot start, at or below this phone battery percentage. */
    const val LOW_BATTERY_PERCENT: Int = 15

    /** Shortest session limit a user may configure. */
    const val MIN_SESSION_LIMIT_MS: Long = 60L * 1000L

    /** Shortest break-reminder interval accepted. */
    const val MIN_BREAK_REMINDER_MS: Long = 5L * 60L * 1000L

    fun validate(limits: SessionLimits): Boolean =
        limits.sessionLimitMs in MIN_SESSION_LIMIT_MS..ABSOLUTE_MAX_SESSION_MS &&
            limits.intensityCap in 0.0..1.0 &&
            (limits.dailyRemainingMs == null || limits.dailyRemainingMs >= 0) &&
            (limits.breakReminderIntervalMs == null || limits.breakReminderIntervalMs >= MIN_BREAK_REMINDER_MS) &&
            validShares(limits.channelShares)

    private fun validShares(shares: List<Double>?): Boolean =
        shares == null || (shares.size <= MAX_ACTUATOR_CHANNELS && shares.all { !it.isNaN() && it in 0.0..1.0 })

    /**
     * Music-driven output may reach a physical device only if that model has
     * been physically validated (its stop checked on real hardware, see
     * docs/PHYSICAL_VALIDATION.md), which is recorded per model as
     * CompatibilityStatus.HARDWARE_VALIDATED and reported as
     * DeviceCapabilities.safetyValidated. Until then "Follow music" runs on
     * the simulated device only. Never inferred from automated tests.
     */
    fun musicAllowed(simulatedDevice: Boolean, physicallyValidated: Boolean): Boolean =
        simulatedDevice || physicallyValidated

    /** Refusal for a music-driven session, or null if allowed. */
    fun checkSource(source: PatternSource, simulatedDevice: Boolean, physicallyValidated: Boolean): StartRefusal? =
        if (source == PatternSource.MUSIC && !musicAllowed(simulatedDevice, physicallyValidated)) {
            StartRefusal.MUSIC_NEEDS_SIMULATED_DEVICE
        } else {
            null
        }

    fun isPhoneBatteryTooLow(percent: Int): Boolean = percent <= LOW_BATTERY_PERCENT

    /** Decide whether a new session may start. Order matters: the most important refusal wins. */
    fun checkStart(
        limits: SessionLimits,
        phoneBatteryPercent: Int?,
        deviceReady: Boolean,
    ): StartRefusal? = when {
        !validate(limits) -> StartRefusal.INVALID_LIMITS
        phoneBatteryPercent == null -> StartRefusal.PHONE_BATTERY_UNKNOWN
        isPhoneBatteryTooLow(phoneBatteryPercent) -> StartRefusal.PHONE_BATTERY_LOW
        limits.dailyRemainingMs != null && limits.dailyRemainingMs < MIN_SESSION_LIMIT_MS ->
            StartRefusal.DAILY_LIMIT_REACHED
        !deviceReady -> StartRefusal.DEVICE_NOT_READY
        else -> null
    }

    /** The limit actually enforced: the shortest of the hard cap, user limit and daily allowance. */
    fun effectiveLimitMs(limits: SessionLimits): Long {
        var limit = min(limits.sessionLimitMs, ABSOLUTE_MAX_SESSION_MS)
        limits.dailyRemainingMs?.let { limit = min(limit, it) }
        return limit
    }

    /** Which limit the effective limit came from, so the stop reason is accurate. */
    fun limitReason(limits: SessionLimits): StopReason {
        val daily = limits.dailyRemainingMs
        return if (daily != null && daily < min(limits.sessionLimitMs, ABSOLUTE_MAX_SESSION_MS)) {
            StopReason.DAILY_LIMIT
        } else {
            StopReason.TIME_LIMIT
        }
    }

    /**
     * Merge limits changed during an active session. The session duration can
     * only be shortened mid-session (lengthening takes effect next session);
     * the daily allowance is fixed at start; the intensity cap follows the user.
     */
    fun mergeMidSession(current: SessionLimits, requested: SessionLimits): SessionLimits {
        if (!validate(requested)) return current
        return current.copy(
            sessionLimitMs = min(current.sessionLimitMs, requested.sessionLimitMs),
            intensityCap = requested.intensityCap,
            breakReminderIntervalMs = requested.breakReminderIntervalMs,
            channelShares = requested.channelShares,
        )
    }

    /**
     * The cap (0..1) for each channel: the overall cap times the channel's
     * share. Channels of a kind the engine does not drive are always 0. Never
     * above [SessionLimits.intensityCap] for any channel.
     */
    fun channelCaps(limits: SessionLimits, channels: List<ActuatorChannel>): DoubleArray {
        val global = if (limits.intensityCap.isNaN()) 0.0 else limits.intensityCap.coerceIn(0.0, 1.0)
        return DoubleArray(channels.size) { i ->
            val channel = channels[i]
            if (channel.kind != ActuatorKind.VIBRATION) return@DoubleArray 0.0
            val share = limits.channelShares?.getOrNull(i) ?: 1.0
            if (share.isNaN()) 0.0 else global * share.coerceIn(0.0, 1.0)
        }
    }

    /** True when per-channel settings leave at least one driven channel switched on. */
    fun anyChannelEnabled(limits: SessionLimits, channels: List<ActuatorChannel>): Boolean {
        val shares = limits.channelShares ?: return true
        return channels.any { it.kind == ActuatorKind.VIBRATION && (shares.getOrNull(it.index) ?: 1.0) > 0.0 }
    }

    /**
     * Convert requested channel levels into device steps. Every channel passes
     * through [clampLevel] with its own cap, which is never above the overall cap.
     */
    fun clampFrame(levels: DoubleArray, limits: SessionLimits, channels: List<ActuatorChannel>): List<Int> {
        val caps = channelCaps(limits, channels)
        return channels.map { c -> clampLevel(levels.getOrElse(c.index) { 0.0 }, caps[c.index], c.maxStep) }
    }

    /**
     * Convert a requested level (0..1) into a device step, applying the user's
     * cap and the device's maximum step. NaN or out-of-range input yields 0.
     */
    fun clampLevel(requested: Double, intensityCap: Double, deviceMaxStep: Int): Int {
        if (deviceMaxStep <= 0 || requested.isNaN() || intensityCap.isNaN()) return 0
        val cap = intensityCap.coerceIn(0.0, 1.0)
        val level = requested.coerceIn(0.0, 1.0)
        val capped = min(level, cap)
        // Floor so rounding can never exceed the cap.
        val step = floor(capped * deviceMaxStep + 1e-9).toInt()
        val capStep = floor(cap * deviceMaxStep + 1e-9).toInt()
        return step.coerceIn(0, capStep)
    }

    /** Check made on every tick. Returns the reason to stop, or null to continue. */
    fun evaluateTick(elapsedMs: Long, limits: SessionLimits, phoneBatteryPercent: Int?): StopReason? = when {
        phoneBatteryPercent != null && isPhoneBatteryTooLow(phoneBatteryPercent) -> StopReason.PHONE_BATTERY_LOW
        elapsedMs >= effectiveLimitMs(limits) -> limitReason(limits)
        else -> null
    }
}
