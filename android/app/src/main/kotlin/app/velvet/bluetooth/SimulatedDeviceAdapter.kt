package app.velvet.bluetooth

import app.velvet.core.ActuatorChannel
import app.velvet.core.Cancellable
import app.velvet.core.CommandEvent
import app.velvet.core.CommandKind
import app.velvet.core.CommandStage
import app.velvet.core.DeviceAdapter
import app.velvet.core.DeviceAdapterListener
import app.velvet.core.DeviceCapabilities
import app.velvet.core.DeviceDescriptor
import app.velvet.core.DeviceLinkState
import app.velvet.core.Scheduler
import app.velvet.core.StopConfirmation

/**
 * Developer tool: a pretend two-motor device (the Edge layout) for exploring
 * Velvet without hardware. It never touches Bluetooth, never transmits
 * anything, and is labelled "Simulated" everywhere it appears. It goes
 * through the real session runtime, safety controller, caps, smoothing and
 * stop paths, so what it records is exactly what a real device would have
 * been asked to do.
 */
class SimulatedDeviceAdapter(private val scheduler: Scheduler) : DeviceAdapter {
    override val descriptor = DeviceDescriptor(
        address = ADDRESS,
        advertisedName = NAME,
        protocol = PROTOCOL,
        modelCode = MODEL_CODE,
        modelName = NAME,
    )

    override var linkState: DeviceLinkState = DeviceLinkState.DISCONNECTED
        private set

    override var capabilities: DeviceCapabilities? = null
        private set

    override var listener: DeviceAdapterListener? = null

    override val simulated: Boolean get() = true

    private var token = 0L
    private val levels = IntArray(CHANNELS)
    private var pending: Cancellable? = null

    /** Current pretend motor levels, 0..[MAX_STEP]. */
    fun levels(): List<Int> = levels.toList()

    override fun connect() {
        if (linkState != DeviceLinkState.DISCONNECTED) return
        setState(DeviceLinkState.CONNECTING)
        pending = scheduler.postDelayed(CONNECT_DELAY_MS) {
            setState(DeviceLinkState.IDENTIFYING)
            pending = scheduler.postDelayed(CONNECT_DELAY_MS) {
                capabilities = DeviceCapabilities(
                    maxIntensityStep = MAX_STEP,
                    reportsBattery = true,
                    acknowledgesCommands = true,
                    verifiedDeviceSideTimeout = false,
                    safetyValidated = false,
                    channels = ActuatorChannel.numbered(CHANNELS, MAX_STEP),
                )
                setState(DeviceLinkState.READY)
                listener?.onBatteryLevel(SIMULATED_BATTERY)
            }
        }
    }

    override fun beginSession(token: Long) {
        this.token = token
    }

    override fun setOutput(token: Long, steps: List<Int>) {
        if (linkState != DeviceLinkState.READY || token == 0L || token != this.token || steps.size != CHANNELS) return
        for (i in 0 until CHANNELS) {
            val v = steps[i].coerceIn(0, MAX_STEP)
            if (v != levels[i]) {
                levels[i] = v
                record(CommandKind.OUTPUT, "motor ${i + 1} → $v")
            }
        }
    }

    override fun stop(onComplete: (StopConfirmation) -> Unit) {
        token = 0L
        if (linkState != DeviceLinkState.READY) {
            onComplete(StopConfirmation.UNCONFIRMED)
            return
        }
        for (i in 0 until CHANNELS) {
            levels[i] = 0
            record(CommandKind.STOP, "motor ${i + 1} → 0")
        }
        // Answered by the simulation itself; nothing physical is involved.
        scheduler.postDelayed(STOP_DELAY_MS) { onComplete(StopConfirmation.ACKNOWLEDGED) }
    }

    override fun requestBattery() {
        if (linkState == DeviceLinkState.READY) listener?.onBatteryLevel(SIMULATED_BATTERY)
    }

    override fun disconnect() {
        pending?.cancel()
        pending = null
        token = 0L
        levels.fill(0)
        capabilities = null
        setState(DeviceLinkState.DISCONNECTED)
    }

    private fun record(kind: CommandKind, text: String) {
        val now = scheduler.nowElapsedMs()
        val label = "(simulated) $text"
        listener?.onCommand(CommandEvent(now, CommandStage.SENT, kind, label))
        listener?.onCommand(CommandEvent(now, CommandStage.ACKNOWLEDGED, kind, label))
    }

    private fun setState(state: DeviceLinkState) {
        if (linkState == state) return
        linkState = state
        listener?.onLinkStateChanged(state)
    }

    companion object {
        const val ADDRESS = "SIMULATED"
        const val NAME = "Simulated device"
        const val PROTOCOL = "simulated"
        const val MODEL_CODE = "SIM2"
        const val CHANNELS = 2
        const val MAX_STEP = 20
        const val SIMULATED_BATTERY = 100
        private const val CONNECT_DELAY_MS = 300L
        private const val STOP_DELAY_MS = 20L
    }
}
