package app.velvet.platform

import app.velvet.core.Cancellable
import app.velvet.core.Scheduler

/** Bluetooth adapter power state, independent of Android's integer constants. */
enum class AdapterPower { OFF, TURNING_ON, ON, TURNING_OFF }

/**
 * Process-wide coordinator for "turn Bluetooth on".
 *
 * - At most one system prompt is shown at a time. A second request made while
 *   a prompt is open (a repeated tap, or a UI that restarted underneath the
 *   prompt) joins the open request instead of showing another prompt.
 * - Success is reported only once Android says the adapter is fully [AdapterPower.ON].
 *   Some phones close the prompt while the radio is still turning on; in that
 *   case the answer waits for the adapter's state broadcast.
 * - Declining, cancelling, or the radio failing to come up reports `false`.
 *   The wait for the radio is bounded by [TURN_ON_TIMEOUT_MS] so a radio that
 *   never reports never leaves a caller hanging.
 *
 * Lives in the process (not the activity) so a result delivered to a recreated
 * activity still reaches every caller. Main thread only.
 */
class BluetoothActivation(private val scheduler: Scheduler) {
    enum class Phase { IDLE, PROMPTING, WAITING_FOR_ON }

    var phase: Phase = Phase.IDLE
        private set

    /** System prompts shown since the process started. For diagnostics and tests. */
    var promptsShown: Int = 0
        private set

    private val waiters = mutableListOf<(Boolean) -> Unit>()
    private var timeout: Cancellable? = null

    /**
     * Ask for Bluetooth to be on. [onResult] is called exactly once.
     * Returns true when the caller must now show the system prompt (and then
     * report back through [onPromptResult] or [onPromptFailed]).
     */
    fun request(power: AdapterPower, onResult: (Boolean) -> Unit): Boolean {
        if (power == AdapterPower.ON && phase == Phase.IDLE) {
            onResult(true)
            return false
        }
        waiters += onResult
        if (phase != Phase.IDLE) return false
        if (power == AdapterPower.TURNING_ON) {
            waitForOn()
            return false
        }
        phase = Phase.PROMPTING
        promptsShown++
        return true
    }

    /** The system prompt closed. [accepted] is Android's RESULT_OK. */
    fun onPromptResult(accepted: Boolean, power: AdapterPower) {
        if (phase != Phase.PROMPTING) return
        when {
            power == AdapterPower.ON -> finish(true)
            power == AdapterPower.TURNING_ON -> waitForOn()
            // Accepted, but the state broadcast has not even started yet.
            accepted && power == AdapterPower.OFF -> waitForOn()
            else -> finish(false)
        }
    }

    /** The prompt could not be shown (no permission, no handler). */
    fun onPromptFailed() {
        if (phase == Phase.PROMPTING) finish(false)
    }

    /** From the adapter state broadcast. */
    fun onAdapterPower(power: AdapterPower) {
        when (power) {
            AdapterPower.ON -> if (phase != Phase.IDLE) finish(true)
            AdapterPower.OFF, AdapterPower.TURNING_OFF -> if (phase == Phase.WAITING_FOR_ON) finish(false)
            AdapterPower.TURNING_ON -> Unit
        }
    }

    private fun waitForOn() {
        phase = Phase.WAITING_FOR_ON
        timeout?.cancel()
        timeout = scheduler.postDelayed(TURN_ON_TIMEOUT_MS) {
            timeout = null
            if (phase == Phase.WAITING_FOR_ON) finish(false)
        }
    }

    private fun finish(on: Boolean) {
        timeout?.cancel()
        timeout = null
        phase = Phase.IDLE
        val callbacks = waiters.toList()
        waiters.clear()
        callbacks.forEach { it(on) }
    }

    companion object {
        /** Upper bound for the radio to report ON after the person allowed it. */
        const val TURN_ON_TIMEOUT_MS = 10_000L
    }
}
