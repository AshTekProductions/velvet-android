package app.velvet.bluetooth.lovense

import app.velvet.core.StopConfirmation
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Replies that arrive before Android reports the write complete, replies
 * without a ';' terminator, and padded or fragmented replies. Physical
 * devices may do any of these; none of them may be dropped, and none may let
 * a second write start before the radio has finished the first.
 */
class EarlyReplyPipelineTest {
    private val scheduler = ManualScheduler()
    private val written = mutableListOf<String>()
    private val traces = mutableListOf<String>()
    private val faults = mutableListOf<String>()

    private fun pipeline(scheme: OutputScheme? = OutputScheme.SINGLE) = LovenseCommandPipeline(
        scheduler,
        { bytes -> written += String(bytes, Charsets.US_ASCII); true },
        onUnsolicitedBattery = {},
        onOutputFault = { faults += it },
        trace = { traces += it },
    ).apply { outputScheme = scheme }

    private fun LovenseCommandPipeline.reply(text: String) = onNotification(text.toByteArray(Charsets.US_ASCII))

    @Test
    fun deviceTypeReplyBeforeWriteCallbackIsKept() {
        val p = pipeline(scheme = null)
        var answer: String? = "unset"
        p.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        p.reply("P:37:FC2A9E1B2C3D;") // arrives before onCharacteristicWrite
        assertEquals("unset", answer)
        p.onWriteComplete(true)
        assertEquals("P:37:FC2A9E1B2C3D", answer)
        assertTrue(traces.any { "before Android confirmed the write" in it })
    }

    @Test
    fun earlyReplyIsDiscardedIfTheWriteFails() {
        val p = pipeline(scheme = null)
        var answer: String? = "unset"
        p.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        p.reply("P:37:FC2A9E1B2C3D;")
        p.onWriteComplete(false)
        assertNull(answer)
    }

    @Test
    fun nextWriteWaitsForWriteCallbackEvenAfterEarlyReply() {
        val p = pipeline()
        p.beginSession(1)
        p.setLevel(1, 5)
        p.setLevel(1, 9)
        p.reply("OK;") // reply to Vibrate:5, write not yet confirmed
        assertEquals(listOf("Vibrate:5;"), written)
        p.onWriteComplete(true)
        assertEquals(listOf("Vibrate:5;", "Vibrate:9;"), written)
        assertEquals(5, p.confirmedFrame()[0])
    }

    @Test
    fun motorCommandAcknowledgedEarlyIsNotAFault() {
        val p = pipeline()
        p.beginSession(1)
        p.setLevel(1, 7)
        p.reply("OK;")
        p.onWriteComplete(true)
        scheduler.advanceBy(LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS * 3)
        assertTrue(faults.isEmpty())
        assertEquals(7, p.lastSentLevel)
    }

    @Test
    fun stopAcknowledgedEarlyIsAcknowledged() {
        val p = pipeline()
        var result: StopConfirmation? = null
        p.stop { result = it }
        p.onWriteComplete(true) // deliver pass
        p.reply("OK;") // its answer: confirm pass starts
        p.reply("OK;") // confirm answer, before the write callback
        assertNull(result)
        p.onWriteComplete(true)
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
    }

    @Test
    fun twoMotorStopAcknowledgedEarlyOnBothParts() {
        val p = pipeline(OutputScheme.DUAL)
        var result: StopConfirmation? = null
        p.stop { result = it }
        p.reply("OK;")
        p.onWriteComplete(true)
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;"), written)
        p.reply("OK;")
        p.onWriteComplete(true)
        assertEquals("both deliver answers in: confirm at once", 3, written.size)
        p.reply("OK;")
        p.onWriteComplete(true)
        p.reply("OK;")
        p.onWriteComplete(true)
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;", "Vibrate2:0;"), written)
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
    }

    @Test
    fun stopRequestedWhileEarlyAcknowledgedLevelWaitsStillStops() {
        val p = pipeline()
        p.beginSession(1)
        p.setLevel(1, 12)
        p.reply("OK;") // early OK for Vibrate:12
        var result: StopConfirmation? = null
        p.stop { result = it }
        assertEquals(listOf("Vibrate:12;"), written)
        p.onWriteComplete(true)
        assertEquals(listOf("Vibrate:12;", "Vibrate:0;"), written)
        p.onWriteComplete(true)
        p.reply("OK;") // answers the deliver pass; the early OK was Vibrate:12's
        p.onWriteComplete(true)
        p.reply("OK;")
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
    }


    @Test
    fun unterminatedReplyIsTakenAfterSilence() {
        val p = pipeline(scheme = null)
        var answer: String? = null
        p.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        p.onWriteComplete(true)
        p.reply("P:37:FC2A9E1B2C3D")
        assertNull(answer)
        scheduler.advanceBy(LovenseCommandPipeline.RX_IDLE_FLUSH_MS)
        assertEquals("P:37:FC2A9E1B2C3D", answer)
    }

    @Test
    fun fragmentsArrivingWithinTheQuietTimeAreJoined() {
        val p = pipeline(scheme = null)
        var answer: String? = null
        p.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        p.onWriteComplete(true)
        p.reply("P:3")
        scheduler.advanceBy(LovenseCommandPipeline.RX_IDLE_FLUSH_MS - 50)
        p.reply("7:FC2A9E1B2C3D;")
        assertEquals("P:37:FC2A9E1B2C3D", answer)
        scheduler.advanceBy(1_000)
        assertEquals("P:37:FC2A9E1B2C3D", answer)
    }

    @Test
    fun paddingAndLineBreaksAreIgnored() {
        val p = pipeline(scheme = null)
        var answer: String? = null
        p.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        p.onWriteComplete(true)
        p.onNotification("P:37:FC2A9E1B2C3D;\r\n".toByteArray(Charsets.US_ASCII) + ByteArray(3))
        assertEquals("P:37:FC2A9E1B2C3D", answer)
    }

    @Test
    fun slowReplyWithinTimeoutIsAccepted() {
        val p = pipeline(scheme = null)
        var answer: String? = null
        p.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        p.onWriteComplete(true)
        scheduler.advanceBy(LovenseCommandPipeline.QUERY_REPLY_TIMEOUT_MS - 1)
        p.reply("P:37:FC2A9E1B2C3D;")
        assertEquals("P:37:FC2A9E1B2C3D", answer)
    }

    @Test
    fun missingReplyIsTracedAsTimeout() {
        val p = pipeline(scheme = null)
        var called = false
        p.query(LovenseQuery.DEVICE_TYPE) { called = true; assertNull(it) }
        p.onWriteComplete(true)
        scheduler.advanceBy(LovenseCommandPipeline.QUERY_REPLY_TIMEOUT_MS)
        assertTrue(called)
        assertTrue(traces.any { it.startsWith("Identification request: no reply within") })
    }

    @Test
    fun unrecognisedReplyIsTracedNotSilentlyDropped() {
        val p = pipeline(scheme = null)
        p.query(LovenseQuery.DEVICE_TYPE) { }
        p.onWriteComplete(true)
        p.reply("ERR;")
        assertTrue(traces.any { it.startsWith("Reply not recognised") })
    }

    @Test
    fun noActuatorCommandIsSentBeforeIdentification() {
        val p = pipeline(scheme = null)
        p.beginSession(1)
        p.setLevel(1, 10)
        var result: StopConfirmation? = null
        p.stop { result = it }
        assertTrue(written.isEmpty())
        assertEquals(StopConfirmation.UNCONFIRMED, result)
        assertFalse(faults.isNotEmpty())
    }
}
