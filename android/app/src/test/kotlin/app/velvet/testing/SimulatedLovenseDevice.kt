package app.velvet.testing

import app.velvet.bluetooth.lovense.LovenseCommandPipeline
import app.velvet.bluetooth.lovense.LovenseModel
import app.velvet.bluetooth.lovense.LovenseProtocol
import app.velvet.core.DeviceAdapter
import app.velvet.core.DeviceAdapterListener
import app.velvet.core.DeviceCapabilities
import app.velvet.core.DeviceDescriptor
import app.velvet.core.DeviceLinkState
import app.velvet.core.StopConfirmation

/**
 * Simulated Lovense hardware, driven through Velvet's real
 * [LovenseCommandPipeline] in virtual time. Test-only: it can never ship.
 *
 * It parses every command the pipeline writes, applies it to per-motor state
 * with a timeline, and answers like a device would ("OK;" after a latency),
 * with switches for the failures that matter: a motor that stops answering, a
 * write the radio rejects, and a dropped link.
 */
class SimulatedLovenseDevice(
    private val scheduler: ManualScheduler,
    val model: LovenseModel,
    /** Time for the radio to report a write as done. */
    var writeLatencyMs: Long = 10,
    /** Time from write to the device's "OK;". */
    var ackLatencyMs: Long = 40,
) : DeviceAdapter {
    data class Change(val atMs: Long, val motor: Int, val level: Int)

    /** Every command the device received, with its arrival time. */
    val received = mutableListOf<Pair<Long, String>>()

    /** Every motor level change, in order. */
    val timeline = mutableListOf<Change>()

    /** Finger motion values seen in Mply packets (Flexer). Must always be 0. */
    val fingerValues = mutableListOf<Int>()

    /** Motor indexes (0-based) whose commands get no "OK;". */
    val silentMotors = mutableSetOf<Int>()

    /**
     * False for a device that answers queries but never answers motor or
     * stop commands with "OK;" at all.
     */
    var repliesOk = true

    /** False once the device stops answering queries ("DeviceType;", "Battery;"). */
    var answersQueries = true

    /** Motor indexes whose writes the radio refuses to start. */
    val refusedMotors = mutableSetOf<Int>()

    /**
     * Writes the radio delivers but the device then loses without acting on
     * them (and without answering), counted down per write. Models a
     * command dropped inside the device.
     */
    var lostWrites = 0

    var linkUp = true
        private set

    private val motors = IntArray(model.vibrationMotors)

    /** Current physical level of each motor. */
    fun levels(): List<Int> = motors.toList()

    override val descriptor = DeviceDescriptor("AA:BB:CC:00:00:01", "LVS-Sim", LovenseProtocol.PROTOCOL_ID, model.identifier, model.name)
    override var linkState: DeviceLinkState = DeviceLinkState.READY
        private set
    override val capabilities: DeviceCapabilities? = DeviceCapabilities(
        maxIntensityStep = LovenseProtocol.MAX_VIBRATE_STEP,
        reportsBattery = true,
        acknowledgesCommands = true,
        verifiedDeviceSideTimeout = false,
        safetyValidated = model.status == app.velvet.bluetooth.lovense.CompatibilityStatus.HARDWARE_VALIDATED,
        channels = model.channels,
    )
    override var listener: DeviceAdapterListener? = null

    /** Frames Velvet asked for, with the time it asked. */
    val requestedFrames = mutableListOf<Pair<Long, List<Int>>>()
    var outputFaults = mutableListOf<String>()
    var batteryReplies = 0

    val pipeline = LovenseCommandPipeline(
        scheduler,
        ::onWrite,
        onUnsolicitedBattery = {},
        onOutputFault = { code ->
            outputFaults += code
            listener?.onOutputFault(code)
        },
        onCommand = { listener?.onCommand(it) },
    ).also {
        it.outputScheme = model.scheme
        it.expectedDeviceType = model.identifier
    }

    override val stopInProgress: Boolean get() = pipeline.stopInProgress

    override fun connect() = Unit

    override fun beginSession(token: Long) = pipeline.beginSession(token)

    override fun setOutput(token: Long, steps: List<Int>) {
        requestedFrames += scheduler.nowElapsedMs() to steps
        if (linkState == DeviceLinkState.READY) pipeline.setOutput(token, steps)
    }

    override fun stop(onComplete: (StopConfirmation) -> Unit) {
        if (linkState != DeviceLinkState.READY) {
            onComplete(StopConfirmation.UNCONFIRMED)
            return
        }
        pipeline.stop(onComplete)
    }

    override fun requestBattery() {
        pipeline.query(app.velvet.bluetooth.lovense.LovenseQuery.BATTERY) { reply ->
            if (reply != null) batteryReplies++
        }
    }

    override fun disconnect() {
        linkUp = false
        pipeline.close()
        linkState = DeviceLinkState.DISCONNECTED
    }

    /** The link drops: in-flight work fails and the session is told. */
    fun dropLink() {
        linkUp = false
        pipeline.close()
        linkState = DeviceLinkState.DISCONNECTED
        listener?.onConnectionLost()
    }

    /** Bluetooth comes back. Velvet must not resume anything by itself. */
    fun restoreLink() {
        linkUp = true
        linkState = DeviceLinkState.READY
    }

    /** Level writes (not stops or queries) received, as text. */
    fun outputCommands(): List<String> = received.map { it.second }.filter { it.startsWith("Vibrate") || it.startsWith("Mply") }

    private fun onWrite(bytes: ByteArray): Boolean {
        if (!linkUp) return false
        val text = String(bytes, Charsets.US_ASCII)
        val targets = motorsOf(text)
        if (targets.any { it in refusedMotors }) return false
        val now = scheduler.nowElapsedMs()
        received += now to text
        val silent = targets.any { it in silentMotors }
        scheduler.postDelayed(writeLatencyMs) {
            if (!linkUp) return@postDelayed
            val lost = lostWrites > 0 && text != "DeviceType;" && text != "Battery;"
            if (lost) lostWrites--
            if (!lost) apply(text)
            pipeline.onWriteComplete(true)
            val reply = if (lost) null else reply(text)
            if (!silent && reply != null) {
                scheduler.postDelayed(ackLatencyMs) {
                    if (linkUp) pipeline.onNotification(reply.toByteArray(Charsets.US_ASCII))
                }
            }
        }
        return true
    }

    private fun motorsOf(text: String): List<Int> = when {
        text.startsWith("Vibrate:") -> motors.indices.toList()
        text.startsWith("Vibrate") -> listOf(text[7].digitToInt() - 1)
        text.startsWith("Mply:") -> listOf(0, 1)
        else -> emptyList()
    }

    private fun apply(text: String) {
        val body = text.removeSuffix(";")
        val now = scheduler.nowElapsedMs()
        fun set(motor: Int, level: Int) {
            if (motors[motor] != level) {
                motors[motor] = level
                timeline += Change(now, motor, level)
            }
        }
        when {
            body.startsWith("Vibrate:") -> {
                val v = body.substringAfter(':').toInt()
                motors.indices.forEach { set(it, v) }
            }
            body.startsWith("Vibrate") -> set(body[7].digitToInt() - 1, body.substringAfter(':').toInt())
            body.startsWith("Mply:") -> {
                val parts = body.split(':')
                set(0, parts[1].toInt())
                set(1, parts[2].toInt())
                fingerValues += parts[3].toInt()
            }
        }
    }

    private fun reply(text: String): String? = when (text) {
        "DeviceType;" -> if (answersQueries) "${model.identifier}:12:AABBCC000001;" else null
        "Battery;" -> if (answersQueries) "80;" else null
        else -> if (repliesOk) "OK;" else null
    }
}
