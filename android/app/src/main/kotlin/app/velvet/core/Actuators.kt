package app.velvet.core

/**
 * What an actuator physically does. Only [VIBRATION] is ever commanded by the
 * session engine. New kinds can be described here for future devices; the
 * engine leaves any channel of a kind it does not drive at zero.
 */
enum class ActuatorKind { VIBRATION }

/**
 * One independently addressable output of a device, as verified for the
 * identified model. Channel numbering is the protocol's own addressing
 * (e.g. Lovense "Vibrate1"/"Vibrate2"). It says nothing about where the motor
 * sits on the device: [placement] is only filled in once physically verified.
 */
data class ActuatorChannel(
    /** Zero-based position in an output frame. */
    val index: Int,
    val kind: ActuatorKind,
    /** Steps above zero this channel accepts (e.g. 20 for Lovense vibration). */
    val maxStep: Int,
    /** Neutral name shown to the user, e.g. "Motor 1". */
    val label: String,
    /** Physical position (e.g. "internal"), or null when not verified on hardware. */
    val placement: String? = null,
) {
    init {
        require(index >= 0) { "index must be >= 0" }
        require(maxStep > 0) { "maxStep must be > 0" }
    }

    val placementVerified: Boolean get() = placement != null

    companion object {
        /** The one channel of a single-actuator device. */
        fun single(maxStep: Int): List<ActuatorChannel> =
            listOf(ActuatorChannel(0, ActuatorKind.VIBRATION, maxStep, "Motor"))

        /** [count] vibration channels named "Motor 1".."Motor N", placement unverified. */
        fun numbered(count: Int, maxStep: Int): List<ActuatorChannel> =
            if (count == 1) {
                single(maxStep)
            } else {
                List(count) { ActuatorChannel(it, ActuatorKind.VIBRATION, maxStep, "Motor ${it + 1}") }
            }
    }
}

/** Maximum channels any frame may carry. Bounds every per-channel array. */
const val MAX_ACTUATOR_CHANNELS = 8

/**
 * Health of the command link, for the optional developer diagnostics screen.
 * Counts and timings only: never command contents, addresses or user data.
 */
data class LinkDiagnostics(
    /** Firmware version from the device's own identification reply, if known. */
    val firmware: Int?,
    /** Time from starting a write to its acknowledgement, most recent. */
    val lastAckLatencyMs: Long?,
    /** Smoothed acknowledgement latency. */
    val averageAckLatencyMs: Long?,
    val maxAckLatencyMs: Long?,
    val acknowledgedCommands: Long,
    /** Output or stop commands that were never acknowledged. */
    val acknowledgementFailures: Long,
    /** Writes the radio refused or failed. */
    val writeFailures: Long,
    /** Frames replaced by a newer one before they were fully sent (never sent late). */
    val supersededFrames: Long,
    /** Work waiting or in flight right now. */
    val queueDepth: Int,
    val outputFaulted: Boolean,
    /** [ACK_REPLY] or [ACK_WRITE_ONLY]: how motor commands are confirmed on this connection. */
    val acknowledgementMode: String = ACK_REPLY,
    /** Motor and stop commands counted as sent without an acknowledgement (write-only devices). */
    val sentWithoutAcknowledgement: Long = 0,
    /** Liveness check-ins the device did not answer (write-only devices). */
    val missedCheckIns: Long = 0,
) {
    companion object {
        const val ACK_REPLY = "reply"
        const val ACK_WRITE_ONLY = "write_only"
    }
}
