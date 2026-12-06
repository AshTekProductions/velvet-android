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
    /**
     * Independently addressable outputs, in frame order. Defaults to one
     * vibration channel, which is how every single-motor device is described.
     */
    val channels: List<ActuatorChannel> = ActuatorChannel.single(maxIntensityStep),
) {
    init {
        require(channels.isNotEmpty() && channels.size <= MAX_ACTUATOR_CHANNELS) { "bad channel count" }
        require(channels.withIndex().all { (i, c) -> c.index == i }) { "channels must be in frame order" }
    }

    /** Vibration motors Velvet drives. */
    val vibrationMotors: Int get() = channels.count { it.kind == ActuatorKind.VIBRATION }
}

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

    /**
     * An output command was not delivered or not acknowledged during a session
     * (for example one motor of two stopped answering). The session must end:
     * the device state is no longer known.
     */
    fun onOutputFault(code: String)

    /** Progress of one command, for diagnostics only. Nothing may depend on it. */
    fun onCommand(event: CommandEvent) {}
}

/**
 * Contract every device integration implements. All methods must be called
 * on the [Scheduler] thread.
 *
 * Output gating: an adapter accepts [setOutput] only for the token passed
 * to the most recent [beginSession]. [stop] revokes the token and clears all
 * pending output, so a stale command can never be transmitted after stopping.
 */
interface DeviceAdapter {
    val descriptor: DeviceDescriptor
    val linkState: DeviceLinkState

    /** Null until the model has been positively identified as supported. */
    val capabilities: DeviceCapabilities?

    var listener: DeviceAdapterListener?

    /** Link health for developer diagnostics, or null if not available. */
    val linkDiagnostics: LinkDiagnostics? get() = null

    /** True while a stop sequence is still being sent. No session may start meanwhile. */
    val stopInProgress: Boolean get() = false

    /** True for the simulated device, which never transmits anything. */
    val simulated: Boolean get() = false

    fun connect()

    /** Authorise output for the session identified by [token]. */
    fun beginSession(token: Long)

    /**
     * Request one step per channel, in [DeviceCapabilities.channels] order.
     * Ignored unless [token] is the authorised token. Adapters send only what
     * changed and report delivery problems via [DeviceAdapterListener.onOutputFault].
     */
    fun setOutput(token: Long, steps: List<Int>)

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
