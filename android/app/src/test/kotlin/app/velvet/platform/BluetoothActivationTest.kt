package app.velvet.platform

import app.velvet.platform.BluetoothActivation.Phase
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BluetoothActivationTest {
    private val scheduler = ManualScheduler()
    private val activation = BluetoothActivation(scheduler)
    private val results = mutableListOf<Boolean>()

    private fun request(power: AdapterPower): Boolean = activation.request(power) { results += it }

    @Test
    fun `already on answers at once without a prompt`() {
        assertFalse(request(AdapterPower.ON))
        assertEquals(listOf(true), results)
        assertEquals(0, activation.promptsShown)
    }

    @Test
    fun `accepted prompt on a phone that waits for the radio reports on`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptResult(accepted = true, power = AdapterPower.ON)
        assertEquals(listOf(true), results)
        assertEquals(Phase.IDLE, activation.phase)
    }

    @Test
    fun `accepted prompt that closes while the radio is still turning on waits for ON`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptResult(accepted = true, power = AdapterPower.TURNING_ON)
        assertTrue("no answer before Android confirms ON", results.isEmpty())
        assertEquals(Phase.WAITING_FOR_ON, activation.phase)
        activation.onAdapterPower(AdapterPower.TURNING_ON)
        assertTrue(results.isEmpty())
        activation.onAdapterPower(AdapterPower.ON)
        assertEquals(listOf(true), results)
    }

    @Test
    fun `accepted before the state broadcast starts still waits for ON`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptResult(accepted = true, power = AdapterPower.OFF)
        assertTrue(results.isEmpty())
        activation.onAdapterPower(AdapterPower.ON)
        assertEquals(listOf(true), results)
    }

    @Test
    fun `declined or cancelled prompt reports off`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptResult(accepted = false, power = AdapterPower.OFF)
        assertEquals(listOf(false), results)
        assertEquals(Phase.IDLE, activation.phase)
    }

    @Test
    fun `a radio that fails to come up reports off`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptResult(accepted = true, power = AdapterPower.TURNING_ON)
        activation.onAdapterPower(AdapterPower.OFF)
        assertEquals(listOf(false), results)
    }

    @Test
    fun `a radio that never reports is bounded by the timeout`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptResult(accepted = true, power = AdapterPower.TURNING_ON)
        scheduler.advanceBy(BluetoothActivation.TURN_ON_TIMEOUT_MS - 1)
        assertTrue(results.isEmpty())
        scheduler.advanceBy(1)
        assertEquals(listOf(false), results)
    }

    @Test
    fun `repeated requests while the prompt is open show one prompt and answer everyone`() {
        assertTrue(request(AdapterPower.OFF))
        assertFalse(request(AdapterPower.OFF))
        assertFalse(request(AdapterPower.OFF))
        assertEquals(1, activation.promptsShown)
        activation.onPromptResult(accepted = true, power = AdapterPower.ON)
        assertEquals(listOf(true, true, true), results)
    }

    @Test
    fun `a request from a UI recreated under the prompt joins the open prompt`() {
        // Old UI asks; the activity is recreated; the new UI asks again.
        assertTrue(request(AdapterPower.OFF))
        assertFalse(request(AdapterPower.OFF))
        // The result is delivered to the recreated activity's launcher.
        activation.onPromptResult(accepted = true, power = AdapterPower.TURNING_ON)
        activation.onAdapterPower(AdapterPower.ON)
        assertEquals(listOf(true, true), results)
        assertEquals(1, activation.promptsShown)
    }

    @Test
    fun `a request while the radio is already turning on waits without a prompt`() {
        assertFalse(request(AdapterPower.TURNING_ON))
        assertEquals(0, activation.promptsShown)
        activation.onAdapterPower(AdapterPower.ON)
        assertEquals(listOf(true), results)
    }

    @Test
    fun `a prompt that cannot be shown reports off and allows a later attempt`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptFailed()
        assertEquals(listOf(false), results)
        assertTrue(request(AdapterPower.OFF))
        assertEquals(2, activation.promptsShown)
    }

    @Test
    fun `stray results and broadcasts while idle change nothing`() {
        activation.onPromptResult(accepted = true, power = AdapterPower.ON)
        activation.onAdapterPower(AdapterPower.ON)
        activation.onAdapterPower(AdapterPower.OFF)
        activation.onPromptFailed()
        assertTrue(results.isEmpty())
        assertEquals(Phase.IDLE, activation.phase)
    }

    @Test
    fun `each caller is answered exactly once even when ON arrives before the prompt result`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onAdapterPower(AdapterPower.ON)
        activation.onPromptResult(accepted = true, power = AdapterPower.ON)
        assertEquals(listOf(true), results)
        assertEquals(0, scheduler.pendingCount())
    }

    @Test
    fun `toggling repeatedly while waiting settles on the first definite state`() {
        assertTrue(request(AdapterPower.OFF))
        activation.onPromptResult(accepted = true, power = AdapterPower.TURNING_ON)
        activation.onAdapterPower(AdapterPower.TURNING_OFF)
        assertEquals(listOf(false), results)
        activation.onAdapterPower(AdapterPower.ON)
        assertEquals(listOf(false), results)
        assertEquals(0, scheduler.pendingCount())
    }
}
