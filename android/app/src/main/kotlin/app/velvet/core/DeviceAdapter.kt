package app.velvet.core

/** Connection state reported by a device adapter. */
enum class DeviceLinkState {
    DISCONNECTED,
    CONNECTING,

    /** Connected; verifying the device model before any output command is allowed. */
    IDENTIFYING,

    /** Identified as a supported model and ready for sessions. */
    READY,

    /** Connected but not a model with a verified control protocol. No output is ever sent. */
    UNSUPPORTED,
}

/**
 * What a connected device can do. Only capabilities verified for the
 * identified model are reported; the UI must not expose anything else.
 */
data class DeviceCapabilities(
    /** Number of discrete intensity steps above zero (e.g. 20 for Lovense vibration). */
    val maxIntensityStep: Int,
    val reportsBattery: Boolean,
    /** Whether the device firmware acknowledges commands. */
    val acknowledgesCommands: Boolean,
    /** Whether the device is known to stop on its own when the link drops. Unverified = false. */
    val verifiedDeviceSideTimeout: Boolean,
    /** True only after physical failure-behaviour testing. Never set from protocol docs alone. */
    val safetyValidated: Boolean,
    /** Vibration motors Velvet drives (together, at one level). */
    val vibrationMotors: Int = 1,
)

data class DeviceDescriptor(
    val address: String,
    val advertisedName: String?,
    val protocol: String,
    val modelCode: String?,
    val modelName: String?,
)

/** Events from an adapter, delivered on the [Scheduler] thread. */
interface DeviceAdapterListener {
    fun onLinkStateChanged(state: DeviceLinkState)

    fun onBatteryLevel(percent: Int)

    /** The link dropped unexpectedly (not via [DeviceAdapter.disconnect]). */
    fun onConnectionLost()

    fun onAdapterError(code: String)
}

/**
 * Contract every device integration implements. All methods must be called
 * on the [Scheduler] thread.
 *
 * Output gating: an adapter accepts [setIntensity] only for the token passed
 * to the most recent [beginSession]. [stop] revokes the token and clears all
 * pending output, so a stale command can never be transmitted after stopping.
 */
interface DeviceAdapter {
    val descriptor: DeviceDescriptor
    val linkState: DeviceLinkState

    /** Null until the model has been positively identified as supported. */
    val capabilities: DeviceCapabilities?

    var listener: DeviceAdapterListener?

    fun connect()

    /** Authorise output for the session identified by [token]. */
    fun beginSession(token: Long)

    /** Request an output step. Ignored unless [token] is the authorised token. */
    fun setIntensity(token: Long, step: Int)

    /**
     * Highest-priority stop. Revokes output authorisation, drops queued
     * commands, sends the device stop command and reports what is known.
     * [onComplete] is invoked exactly once, within a bounded time.
     */
    fun stop(onComplete: (StopConfirmation) -> Unit)

    /** Ask for the device battery level if supported; result via the listener. */
    fun requestBattery()

    fun disconnect()
}
