package app.velvet.bluetooth.lovense

import app.velvet.core.StopConfirmation
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class LovenseCommandPipelineTest {
    private lateinit var scheduler: ManualScheduler
    private lateinit var pipeline: LovenseCommandPipeline
    private val written = mutableListOf<String>()
    private var acceptWrites = true
    private val batteries = mutableListOf<Int>()

    @Before
    fun setUp() {
        scheduler = ManualScheduler()
        pipeline = LovenseCommandPipeline(
            scheduler,
            { bytes ->
                if (acceptWrites) written += String(bytes, Charsets.US_ASCII)
                acceptWrites
            },
            { batteries += it },
        ).apply { outputScheme = OutputScheme.SINGLE }
    }

    private fun completeWrite(success: Boolean = true) = pipeline.onWriteComplete(success)

    private fun reply(text: String) = pipeline.onNotification(text.toByteArray(Charsets.US_ASCII))

    @Test
    fun coalescesLevelsSoOnlyNewestIsSent() {
        pipeline.beginSession(1)
        pipeline.setLevel(1, 3)
        pipeline.setLevel(1, 5)
        pipeline.setLevel(1, 9)
        assertEquals(listOf("Vibrate:3;"), written)
        completeWrite()
        reply("OK;")
        assertEquals(listOf("Vibrate:3;", "Vibrate:9;"), written)
    }

    @Test
    fun rejectsLevelsForStaleOrMissingToken() {
        pipeline.setLevel(1, 5)
        pipeline.beginSession(2)
        pipeline.setLevel(1, 5)
        assertTrue(written.isEmpty())
        assertEquals(2, pipeline.rejectedStaleCommands)
    }

    @Test
    fun stopPreemptsAndDropsPendingOutput() {
        pipeline.beginSession(1)
        pipeline.setLevel(1, 10)
        completeWrite()
        pipeline.setLevel(1, 15) // queued behind the in-flight reply wait
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        assertEquals(listOf("Vibrate:10;", "Vibrate:0;"), written)
        completeWrite() // deliver pass written
        reply("OK;") // owed by the preempted Vibrate:10
        reply("OK;") // answers the deliver pass: the confirm pass starts at once
        assertEquals(listOf("Vibrate:10;", "Vibrate:0;", "Vibrate:0;"), written)
        assertNull(result)
        completeWrite()
        reply("OK;") // the confirm pass acknowledgement
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
        scheduler.advanceBy(5_000)
        assertEquals("pending level must never be sent after stop", 3, written.size)
        pipeline.setLevel(1, 12)
        assertEquals(3, written.size)
    }

    @Test
    fun stopWaitsForInFlightWriteThenGoesFirst() {
        pipeline.beginSession(1)
        pipeline.setLevel(1, 10) // write not yet complete
        pipeline.query(LovenseQuery.BATTERY) { }
        pipeline.stop { }
        assertEquals(listOf("Vibrate:10;"), written)
        completeWrite()
        assertEquals(listOf("Vibrate:10;", "Vibrate:0;"), written)
    }

    @Test
    fun lateOkFromEarlierCommandIsNotTakenAsStopAcknowledgement() {
        pipeline.beginSession(1)
        pipeline.setLevel(1, 10)
        completeWrite() // waiting for OK for Vibrate:10
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        completeWrite() // deliver pass written
        reply("OK;") // the late reply for Vibrate:10
        reply("OK;") // answers the deliver pass
        assertNull(result)
        completeWrite() // confirm pass written
        assertNull("only the confirm pass can be acknowledged", result)
        reply("OK;")
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
    }

    @Test
    fun stopWithoutReplyIsWrittenThreeTimesThenReportedSentOnly() {
        pipeline.beginSession(1)
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        completeWrite() // deliver
        scheduler.advanceBy(LovenseCommandPipeline.STOP_SETTLE_MS)
        assertEquals(listOf("Vibrate:0;", "Vibrate:0;"), written)
        completeWrite() // confirm, unanswered
        scheduler.advanceBy(LovenseCommandPipeline.STOP_REPLY_TIMEOUT_MS + LovenseCommandPipeline.STOP_RETRY_BACKOFF_MS)
        assertEquals(3, written.size)
        completeWrite() // retry, unanswered
        scheduler.advanceBy(LovenseCommandPipeline.STOP_REPLY_TIMEOUT_MS)
        assertEquals(StopConfirmation.COMMAND_SENT, result)
    }

    @Test
    fun stopThatCannotBeWrittenIsRetriedWithBackoffThenUnconfirmed() {
        acceptWrites = false
        var attempts = 0
        pipeline = LovenseCommandPipeline(scheduler, { attempts++; false }, { }).apply { outputScheme = OutputScheme.SINGLE }
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        assertEquals("first attempt is immediate", 1, attempts)
        assertNull("a busy radio is given time, not given up on at once", result)
        scheduler.advanceBy(2_000)
        assertEquals(StopConfirmation.UNCONFIRMED, result)
        assertEquals(LovenseCommandPipeline.MAX_STOP_DELIVER_ATTEMPTS + LovenseCommandPipeline.MAX_STOP_ATTEMPTS, attempts)
    }

    @Test
    fun aBusyRadioThatRecoversStillGetsTheStopOut() {
        var refuse = 1
        pipeline = LovenseCommandPipeline(scheduler, { bytes ->
            if (refuse-- > 0) false else { written += String(bytes, Charsets.US_ASCII); true }
        }, { }).apply { outputScheme = OutputScheme.SINGLE }
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        assertTrue(written.isEmpty())
        scheduler.advanceBy(LovenseCommandPipeline.STOP_RETRY_BACKOFF_MS)
        assertEquals(listOf("Vibrate:0;"), written)
        completeWrite()
        reply("OK;")
        completeWrite()
        reply("OK;")
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
    }

    @Test
    fun writeThatNeverCompletesTimesOut() {
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        scheduler.advanceBy(LovenseCommandPipeline.WRITE_TIMEOUT_MS * 6 + 1_000)
        assertEquals(StopConfirmation.UNCONFIRMED, result)
    }

    @Test
    fun linkLossDuringStopResolvesCallback() {
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        completeWrite()
        pipeline.close()
        assertEquals(StopConfirmation.COMMAND_SENT, result)
    }

    @Test
    fun duplicateStopsShareOneSequence() {
        val results = mutableListOf<StopConfirmation>()
        repeat(10) { pipeline.stop { results += it } }
        completeWrite()
        reply("OK;")
        completeWrite()
        reply("OK;")
        assertEquals("one deliver and one confirm write", 2, written.count { it == "Vibrate:0;" })
        assertEquals(10, results.size)
        assertTrue(results.all { it == StopConfirmation.ACKNOWLEDGED })
    }

    @Test
    fun aStopAfterAnEarlierStopFinishedSendsAgain() {
        var first: StopConfirmation? = null
        pipeline.stop { first = it }
        completeWrite(); reply("OK;"); completeWrite(); reply("OK;")
        assertEquals(StopConfirmation.ACKNOWLEDGED, first)
        var second: StopConfirmation? = null
        pipeline.stop { second = it }
        assertEquals("every press is sent again", 3, written.size)
        completeWrite(); reply("OK;"); completeWrite(); reply("OK;")
        assertEquals(StopConfirmation.ACKNOWLEDGED, second)
        assertEquals(2, pipeline.stopSequences)
    }


    @Test
    fun queriesAreBoundedAndAnswered() {
        val answers = mutableListOf<String?>()
        repeat(LovenseCommandPipeline.MAX_QUEUED_QUERIES + 3) { pipeline.query(LovenseQuery.BATTERY) { answers += it } }
        // One in flight + MAX queued; the rest rejected immediately.
        assertEquals(2, answers.size)
        completeWrite()
        reply("s85;")
        assertEquals("s85", answers[2])
    }

    @Test
    fun deviceTypeReplySplitAcrossNotifications() {
        var answer: String? = null
        pipeline.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        completeWrite()
        reply("S:11:00820")
        reply("59AD3BD;")
        assertEquals("S:11:0082059AD3BD", answer)
    }

    @Test
    fun unsolicitedBatteryIsReported() {
        reply("72;")
        assertEquals(listOf(72), batteries)
    }

    @Test
    fun oversizedGarbageIsDiscarded() {
        pipeline.onNotification(ByteArray(500) { 'A'.code.toByte() })
        reply("12;") // terminates (and discards) the garbage line
        reply("55;")
        assertEquals(listOf(55), batteries)
    }
}
