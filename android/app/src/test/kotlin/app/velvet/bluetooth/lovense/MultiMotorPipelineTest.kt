package app.velvet.bluetooth.lovense

import app.velvet.core.StopConfirmation
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Two-motor (Edge, Dolce) and Flexer behaviour of the command pipeline. */
class MultiMotorPipelineTest {
    private val scheduler = ManualScheduler()
    private val written = mutableListOf<String>()
    private var acceptWrites = true
    private val pipeline = LovenseCommandPipeline(
        scheduler,
        { bytes ->
            if (acceptWrites) written += String(bytes, Charsets.US_ASCII)
            acceptWrites
        },
        {},
    )

    private fun ok() {
        pipeline.onWriteComplete(true)
        pipeline.onNotification("OK;".toByteArray())
    }

    private fun dual() {
        pipeline.outputScheme = OutputScheme.DUAL
        pipeline.beginSession(1)
    }

    @Test fun `a level is written to each motor in turn`() {
        dual()
        pipeline.setLevel(1, 8)
        assertEquals(listOf("Vibrate1:8;"), written)
        pipeline.onWriteComplete(true)
        assertNull("mixed until every motor is set", pipeline.lastSentLevel)
        pipeline.onNotification("OK;".toByteArray())
        assertEquals(listOf("Vibrate1:8;", "Vibrate2:8;"), written)
        ok()
        assertEquals(8, pipeline.lastSentLevel)
    }

    @Test fun `a newer level restarts from the first motor and coalesces`() {
        dual()
        pipeline.setLevel(1, 4)
        pipeline.setLevel(1, 9) // while motor 1 write is in flight
        ok() // Vibrate1:4 acknowledged
        assertEquals(listOf("Vibrate1:4;", "Vibrate1:9;"), written)
        ok()
        ok()
        assertEquals(listOf("Vibrate1:4;", "Vibrate1:9;", "Vibrate2:9;"), written)
        assertEquals(9, pipeline.lastSentLevel)
    }

    @Test fun `every motor is told to stop before any reply is awaited`() {
        dual()
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        assertEquals(listOf("Vibrate1:0;"), written)
        pipeline.onWriteComplete(true) // written; no reply yet
        assertEquals("motor 2 never waits for motor 1's reply", listOf("Vibrate1:0;", "Vibrate2:0;"), written)
        assertNull(result)
    }

    @Test fun `stop is acknowledged only when every motor acknowledges in the confirm pass`() {
        dual()
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        pipeline.onWriteComplete(true)
        pipeline.onWriteComplete(true)
        pipeline.onNotification("OK;".toByteArray())
        assertEquals("deliver answers are counted, the pass waits for both", 2, written.size)
        pipeline.onNotification("OK;".toByteArray())
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;"), written)
        ok()
        assertNull("one motor is not enough", result)
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;", "Vibrate2:0;"), written)
        ok()
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
    }

    @Test fun `second motor unanswered - reported as sent, not acknowledged`() {
        dual()
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        pipeline.onWriteComplete(true)
        pipeline.onWriteComplete(true)
        pipeline.onNotification("OK;".toByteArray())
        pipeline.onNotification("OK;".toByteArray()) // both deliver answers: confirm starts
        ok() // confirm: Vibrate1:0 acknowledged
        pipeline.onWriteComplete(true) // Vibrate2:0 written, no reply
        scheduler.advanceBy(LovenseCommandPipeline.STOP_REPLY_TIMEOUT_MS + LovenseCommandPipeline.STOP_RETRY_BACKOFF_MS)
        pipeline.onWriteComplete(true) // retry written, still no reply
        scheduler.advanceBy(LovenseCommandPipeline.STOP_REPLY_TIMEOUT_MS)
        assertEquals(StopConfirmation.COMMAND_SENT, result)
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;", "Vibrate2:0;", "Vibrate2:0;"), written)
    }

    @Test fun `second motor stop never written - unconfirmed`() {
        dual()
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        pipeline.onWriteComplete(true)
        acceptWrites = false // radio refuses every later write
        scheduler.advanceBy(10_000)
        assertEquals(StopConfirmation.UNCONFIRMED, result)
    }

    @Test fun `link lost between motor stops - unconfirmed`() {
        dual()
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        pipeline.onWriteComplete(true)
        pipeline.close()
        assertEquals(StopConfirmation.UNCONFIRMED, result)
    }

    @Test fun `stop during a level sequence never writes the stale level to the second motor`() {
        dual()
        pipeline.setLevel(1, 15)
        pipeline.onWriteComplete(true) // Vibrate1:15 written, awaiting OK
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        pipeline.onWriteComplete(true) // Vibrate1:0 written
        pipeline.onWriteComplete(true) // Vibrate2:0 written
        pipeline.onNotification("OK;".toByteArray()) // owed reply to Vibrate1:15 (not a stop answer)
        pipeline.onNotification("OK;".toByteArray())
        pipeline.onNotification("OK;".toByteArray()) // both deliver answers
        assertNull(result)
        ok()
        ok()
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
        assertTrue("Vibrate2:15; must never be sent", "Vibrate2:15;" !in written)
        assertEquals(listOf("Vibrate1:15;", "Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;", "Vibrate2:0;"), written)
        pipeline.setLevel(1, 3)
        assertEquals("token revoked by stop", 5, written.size)
    }

    @Test fun `late OK from abandoned level is not taken as a motor's stop acknowledgement`() {
        dual()
        pipeline.setLevel(1, 10)
        pipeline.onWriteComplete(true)
        scheduler.advanceBy(LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS) // no OK: owed
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        pipeline.onWriteComplete(true) // a stop part written
        pipeline.onNotification("OK;".toByteArray()) // the owed late OK
        assertNull(result)
    }

    @Test fun `nothing is ever sent before the model is identified`() {
        pipeline.beginSession(1)
        pipeline.setLevel(1, 5)
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        assertTrue(written.isEmpty())
        assertEquals(StopConfirmation.UNCONFIRMED, result)
    }

    @Test fun `Flexer sends one packet with finger motion always zero`() {
        pipeline.outputScheme = OutputScheme.FLEXER_MPLY
        pipeline.beginSession(1)
        pipeline.setLevel(1, 12)
        ok()
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        ok()
        ok() // the confirm pass
        assertEquals(listOf("Mply:12:12:0;", "Mply:0:0:0;", "Mply:0:0:0;"), written)
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
    }
}
