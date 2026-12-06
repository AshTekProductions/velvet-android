package app.velvet.core

/** Lifecycle phase of the (single) session owned by [SessionRuntime]. */
enum class SessionPhase {
    /** No session has run since the process started. */
    IDLE,

    /** Output is being generated and sent to the device. */
    ACTIVE,

    /** Session processing has ended; the device stop command is in progress. */
    STOPPING,

    /** Session ended and the device stop command was delivered (and possibly acknowledged). */
    STOPPED,

    /** Session ended but Velvet could not confirm the device received the stop command. */
    STOP_UNCONFIRMED,

    /** Session could not continue because of an internal or device fault. */
    FAULTED,
}

/** Why a session ended. Persisted in the archive; never treated as preference feedback. */
enum class StopReason {
    EMERGENCY_STOP,
    NOTIFICATION_STOP,

    /** The user changed the active profile; sessions never carry across profiles. */
    PROFILE_CHANGE,

    /** The user said, in a wellbeing check-in, that they want to stop. */
    WELLBEING_STOP,
    TIME_LIMIT,
    DAILY_LIMIT,
    PHONE_BATTERY_LOW,
    CONNECTION_LOST,
    DEVICE_ERROR,
    SERVICE_UNAVAILABLE,
    APP_TERMINATED,
    DATA_WIPE,
    UNINSTALL,
}

/** What Velvet actually knows about the device after a stop request. */
enum class StopConfirmation {
    /** The device acknowledged the stop command ("OK;"). Physical state is still not observable. */
    ACKNOWLEDGED,

    /** The stop command was handed to the device's Bluetooth stack, but no acknowledgement arrived. */
    COMMAND_SENT,

    /** The stop command could not be delivered (e.g. connection lost). */
    UNCONFIRMED,
}

enum class IntensityStyle { SLOW_BUILD, MEDIUM, HIGH }

enum class Waveform { STEADY, FLUCTUATING, INTENSE }

enum class PatternFlow { RISING, FALLING, WAVE }

enum class SessionMode { ADAPTIVE, SADISTIC }

/**
 * Where a session's requested levels come from. [MUSIC] follows Resonance's
 * analysis of the music being heard; it is governed by the same caps, limits
 * and stops as a pattern, and is allowed only on the simulated device until
 * physically validated (see [SafetyController.MUSIC_ON_PHYSICAL_DEVICES]).
 */
enum class PatternSource { PATTERN, MUSIC }

/** Requested levels from the music being heard. Implemented by Resonance. */
interface MusicLevelSource {
    /** One level per channel, 0..1 as a share of each channel's limit. */
    fun levels(channels: Int, atMs: Long): DoubleArray

    /** Forget envelopes and stop reading analysis. */
    fun release()

    val status: String
    val framesUsed: Long
    val hitsUsed: Long
}

/**
 * Parameters for the pattern generator. Produced by the Dart preference layer,
 * validated here, and always clamped by [SafetyController] before output.
 */
data class PatternSpec(
    val style: IntensityStyle,
    val waveform: Waveform,
    val flow: PatternFlow,
    val mode: SessionMode,
    /** Requested level in 0.0..1.0 before the user's cap is applied. */
    val targetLevel: Double,
    /** Seed for deterministic variation ("Surprise Me" picks a new one). */
    val variationSeed: Int,
    val source: PatternSource = PatternSource.PATTERN,
) {
    init {
        require(targetLevel in 0.0..1.0) { "targetLevel out of range" }
    }
}

/** Limits supplied for one session. Validated by [SafetyController.validate]. */
data class SessionLimits(
    /** User-configured maximum session length (never above [SafetyController.ABSOLUTE_MAX_SESSION_MS]). */
    val sessionLimitMs: Long,
    /** User intensity cap in 0.0..1.0. */
    val intensityCap: Double,
    /** Remaining daily allowance, or null when the optional daily limit is off. */
    val dailyRemainingMs: Long?,
    /** Interval for optional break reminders, or null when off. */
    val breakReminderIntervalMs: Long?,
    /**
     * Optional per-channel limits, by channel index, as a share (0..1) of
     * [intensityCap]. 0 switches a channel off. Missing entries mean 1.0, so a
     * channel can never exceed the overall cap.
     */
    val channelShares: List<Double>? = null,
)

data class StartRequest(
    val sessionName: String,
    val spec: PatternSpec,
    val limits: SessionLimits,
    /** Smoothing between levels. Never applied to stops. */
    val transition: TransitionStyle = TransitionStyle.DEFAULT,
)

sealed interface StartResult {
    data class Started(val sessionId: String) : StartResult

    data class Refused(val reason: StartRefusal) : StartResult
}

enum class StartRefusal {
    ALREADY_ACTIVE,
    DEVICE_NOT_READY,
    PHONE_BATTERY_LOW,
    PHONE_BATTERY_UNKNOWN,
    DAILY_LIMIT_REACHED,
    INVALID_LIMITS,
    STOP_IN_PROGRESS,

    /** A software update is downloading, ready or installing. */
    UPDATE_IN_PROGRESS,

    /** Per-channel settings switch off every motor of the connected device. */
    NO_OUTPUT_ENABLED,

    /** "Follow music" is not yet validated on physical devices; simulated device only. */
    MUSIC_NEEDS_SIMULATED_DEVICE,
}

/** Immutable view of the session, published to the UI and the notification. */
data class SessionSnapshot(
    val phase: SessionPhase,
    val sessionId: String?,
    val sessionName: String?,
    val startedAtWallMs: Long?,
    val elapsedMs: Long,
    val effectiveLimitMs: Long,
    val spec: PatternSpec?,
    val currentPercent: Int,
    val capPercent: Int,
    val stopReason: StopReason?,
    val stopConfirmation: StopConfirmation?,
    val breakReminderCount: Int,
    /** Current output per channel, 0..100, in channel order. Empty when idle. */
    val channelPercents: List<Int> = emptyList(),
    /**
     * Pineapples pressed outside a running session (idle, or after a session
     * ended): Velvet still tells the device to stop. Null if never, otherwise
     * PENDING or the [StopConfirmation] name.
     */
    val standaloneStop: String? = null,
) {
    companion object {
        val IDLE = SessionSnapshot(
            phase = SessionPhase.IDLE,
            sessionId = null,
            sessionName = null,
            startedAtWallMs = null,
            elapsedMs = 0,
            effectiveLimitMs = 0,
            spec = null,
            currentPercent = 0,
            capPercent = 0,
            stopReason = null,
            stopConfirmation = null,
            breakReminderCount = 0,
        )
    }
}

/** Completed session written to the archive outbox. Contains only recorded data. */
data class SessionRecord(
    val sessionId: String,
    val sessionName: String,
    val startedAtWallMs: Long,
    val durationMs: Long,
    val durationApproximate: Boolean,
    val stopReason: StopReason,
    val stopConfirmation: StopConfirmation,
    val spec: PatternSpec?,
    val deviceModel: String?,
    val peakPercent: Int,
    val averagePercent: Int,
    /** Commanded output, 0..100, one value per [sampleIntervalMs]. For several motors, the strongest. */
    val samples: List<Int>,
    val sampleIntervalMs: Long,
    /**
     * Per-motor recordings, in channel order, on the same time base as [samples].
     * Empty for single-motor devices, whose one channel is [samples] itself.
     */
    val channels: List<ChannelRecord> = emptyList(),
)

/** What one motor was commanded to do during a session. Recorded data only. */
data class ChannelRecord(
    val label: String,
    val peakPercent: Int,
    val averagePercent: Int,
    /** 0..100, one value per [SessionRecord.sampleIntervalMs]. */
    val samples: List<Int>,
)
