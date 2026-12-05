package app.velvet.testing

import app.velvet.core.DeviceAdapter
import app.velvet.core.DeviceAdapterListener
import app.velvet.core.DeviceCapabilities
import app.velvet.core.DeviceDescriptor
import app.velvet.core.DeviceLinkState
import app.velvet.core.StopConfirmation

/**
 * Test-only adapter. Lives in the test source set so it can never be shipped
 * or presented as a real device. Records every command it accepts.
 */
class FakeDeviceAdapter(
    var stopBehaviour: StopBehaviour = StopBehaviour.Acknowledge,
) : DeviceAdapter {
    sealed interface StopBehaviour {
        data object Acknowledge : StopBehaviour

        data object SentOnly : StopBehaviour

        /** Never call back; the runtime's stop guard must resolve it. */
        data object Hang : StopBehaviour

        /** Call back later, via [completePendingStop]. */
        data object Deferred : StopBehaviour
    }

    override val descriptor = DeviceDescriptor("00:11:22:33:44:55", "LVS-Test", "fake", "S", "Fake device")
    override var linkState: DeviceLinkState = DeviceLinkState.READY
    override var capabilities: DeviceCapabilities? = DeviceCapabilities(20, true, true, false, false)
    override var listener: DeviceAdapterListener? = null

    private var authorisedToken = 0L

    /** Strongest channel of every accepted frame (one entry per frame). */
    val acceptedSteps = mutableListOf<Int>()

    /** Every accepted frame, in order. */
    val acceptedFrames = mutableListOf<List<Int>>()
    var rejectedSteps = 0
    var stopCalls = 0
    private var deferredStop: ((StopConfirmation) -> Unit)? = null

    override fun connect() {
        linkState = DeviceLinkState.READY
    }

    override fun beginSession(token: Long) {
        authorisedToken = token
    }

    override fun setOutput(token: Long, steps: List<Int>) {
        if (token == 0L || token != authorisedToken) {
            rejectedSteps++
            return
        }
        acceptedFrames += steps
        acceptedSteps += steps.max()
    }

    /** Convenience for tests written against single-channel output. */
    fun setIntensity(token: Long, step: Int) = setOutput(token, List(capabilities?.channels?.size ?: 1) { step })

    override fun stop(onComplete: (StopConfirmation) -> Unit) {
        stopCalls++
        authorisedToken = 0L
        when (stopBehaviour) {
            StopBehaviour.Acknowledge -> onComplete(StopConfirmation.ACKNOWLEDGED)
            StopBehaviour.SentOnly -> onComplete(StopConfirmation.COMMAND_SENT)
            StopBehaviour.Hang -> Unit
            StopBehaviour.Deferred -> deferredStop = onComplete
        }
    }

    fun completePendingStop(confirmation: StopConfirmation) {
        deferredStop?.invoke(confirmation)
        deferredStop = null
    }

    override fun requestBattery() = Unit

    override fun disconnect() {
        linkState = DeviceLinkState.DISCONNECTED
    }

    /** Simulate an unexpected link loss. */
    fun dropLink() {
        linkState = DeviceLinkState.DISCONNECTED
        listener?.onConnectionLost()
    }

    /** Simulate a motor that stopped acknowledging. */
    fun reportOutputFault(code: String = "COMMAND_UNACKNOWLEDGED") {
        listener?.onOutputFault(code)
    }
}
