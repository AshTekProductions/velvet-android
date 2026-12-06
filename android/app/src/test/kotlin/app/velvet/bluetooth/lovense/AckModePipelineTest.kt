package app.velvet.bluetooth.lovense

import app.velvet.core.LinkDiagnostics
import app.velvet.core.StopConfirmation
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A device that answers queries but never answers motor commands with "OK;"
 * (Buttplug.io never waits for that "OK;"), versus devices that must still
 * end the session: one that stops answering, one that answers too slowly, one
 * that acknowledged before and then fell silent, and one that answers as a
 * different model.
 */
class AckModePipelineTest {
    private val scheduler = ManualScheduler()
    private val written = mutableListOf<Pair<Long, String>>()
    private val traces = mutableListOf<String>()
    private val faults = mutableListOf<String>()
    private val modeChanges = mutableListOf<AckMode>()

    /** What the scripted device does. */
    private var answersOk = false
    private var answersQueries = true
    private var model = "P"
    private var okLatencyMs = 30L

    private lateinit var p: LovenseCommandPipeline

    private fun texts() = written.map { it.second }
    private fun motorWrites() = texts().filter { it.startsWith("Vibrate") }

    private fun connect(scheme: OutputScheme = OutputScheme.DUAL) {
        p = LovenseCommandPipeline(
            scheduler,
            { bytes ->
                val text = String(bytes, Charsets.US_ASCII)
                written += scheduler.nowElapsedMs() to text
                scheduler.postDelayed(WRITE_MS) {
                    p.onWriteComplete(true)
                    val reply = when {
                        text == "DeviceType;" -> if (answersQueries) "$model:37:FC2A9E1B2C3D;" else null
                        text == "Battery;" -> if (answersQueries) "77;" else null
                        else -> if (answersOk) "OK;" else null
                    }
                    if (reply != null) {
                        val delay = if (reply == "OK;") okLatencyMs else 20L
                        scheduler.postDelayed(delay) { p.onNotification(reply.toByteArray(Charsets.US_ASCII)) }
                    }
                }
                true
            },
            onUnsolicitedBattery = {},
            onOutputFault = { faults += it },
            trace = { traces += it },
            onAckModeChanged = { modeChanges += it },
        ).apply {
            outputScheme = scheme
            expectedDeviceType = "P"
        }
    }

    /** Session 1 runs until the device's behaviour has been learned. */
    private fun learnWriteOnly() {
        connect()
        p.beginSession(1)
        p.setOutput(1, listOf(3, 0))
        scheduler.advanceBy(2_000)
        assertEquals(AckMode.WRITE_ONLY, p.ackMode)
    }

    @Test fun `a device that never answers OK but answers DeviceType is driven write-only`() {
        connect()
        p.beginSession(1)
        p.setOutput(1, listOf(3, 0))
        scheduler.advanceBy(WRITE_MS + LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS)
        // The unanswered command led to a check, not a fault.
        assertEquals(listOf("Vibrate1:3;", "DeviceType;"), texts())
        assertTrue(faults.isEmpty())
        scheduler.advanceBy(100)
        assertEquals(AckMode.WRITE_ONLY, p.ackMode)
        assertEquals(listOf(AckMode.WRITE_ONLY), modeChanges)
        // Output resumes: motor 1 is re-sent (its state was unknown), then motor 2.
        assertEquals(listOf("Vibrate1:3;", "DeviceType;", "Vibrate1:3;", "Vibrate2:0;"), texts())
        assertEquals(listOf(3, 0), p.confirmedFrame().toList())
        assertTrue(faults.isEmpty())
        assertTrue(traces.any { "does not acknowledge motor commands" in it })
    }

    @Test fun `output is held while the check is outstanding`() {
        connect()
        p.beginSession(1)
        p.setOutput(1, listOf(3, 0))
        scheduler.advanceBy(WRITE_MS + LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS)
        p.setOutput(1, listOf(9, 9))
        // Only the check is in flight; no motor command before it is answered.
        assertEquals(listOf("Vibrate1:3;", "DeviceType;"), texts())
        scheduler.advanceBy(200)
        assertEquals(listOf("Vibrate1:9;", "Vibrate2:9;"), texts().drop(2))
    }

    @Test fun `write-only sessions keep running and the device is checked every second`() {
        learnWriteOnly()
        val before = texts().size
        p.setOutput(1, listOf(5, 6))
        scheduler.advanceBy(10_000)
        assertTrue(faults.isEmpty())
        assertEquals(listOf(5, 6), p.confirmedFrame().toList())
        val checkIns = texts().drop(before).count { it == "DeviceType;" }
        assertTrue("check-ins: $checkIns", checkIns in 9..11)
        val d = p.diagnostics(37)
        assertEquals(LinkDiagnostics.ACK_WRITE_ONLY, d.acknowledgementMode)
        assertTrue(d.sentWithoutAcknowledgement >= 4)
        assertEquals(0L, d.missedCheckIns)
    }

    @Test fun `a write-only device that stops answering check-ins ends the session within about two seconds`() {
        learnWriteOnly()
        p.setOutput(1, listOf(8, 8))
        scheduler.advanceBy(3_000)
        answersQueries = false
        val silentAt = scheduler.nowElapsedMs()
        var faultAt = -1L
        while (faults.isEmpty() && scheduler.nowElapsedMs() - silentAt < 10_000) {
            scheduler.advanceBy(10)
            if (faults.isNotEmpty()) faultAt = scheduler.nowElapsedMs()
        }
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNRESPONSIVE), faults)
        assertTrue("took ${faultAt - silentAt} ms", faultAt - silentAt <= 2_200)
        // Output is refused from now on.
        val count = motorWrites().size
        p.setOutput(1, listOf(9, 9))
        scheduler.advanceBy(2_000)
        assertEquals(count, motorWrites().size)
        assertEquals(2L, p.diagnostics(null).missedCheckIns)
    }

    @Test fun `one missed check-in is retried at once and a later answer keeps the session`() {
        learnWriteOnly()
        answersQueries = false
        var waited = 0
        while (traces.none { "Check-in not answered (1 of 2)" in it } && waited < 5_000) {
            scheduler.advanceBy(10)
            waited += 10
        }
        assertTrue(traces.any { "Check-in not answered (1 of 2)" in it })
        answersQueries = true
        scheduler.advanceBy(5_000)
        assertTrue(faults.isEmpty())
    }

    @Test fun `stopping a write-only device tells every motor to stop, then again, and reports it as sent, not acknowledged`() {
        learnWriteOnly()
        p.setOutput(1, listOf(7, 7))
        scheduler.advanceBy(500)
        val before = texts().size
        var result: StopConfirmation? = null
        p.stop { result = it }
        scheduler.advanceBy(500)
        assertEquals(StopConfirmation.COMMAND_SENT, result)
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;", "Vibrate1:0;", "Vibrate2:0;"), texts().drop(before).filter { it.startsWith("Vibrate") })
        // No check-ins once the session has ended.
        val after = texts().size
        scheduler.advanceBy(5_000)
        assertEquals(after, texts().size)
    }

    @Test fun `a device that answers neither OK nor the check ends the session`() {
        connect()
        answersQueries = false
        p.beginSession(1)
        p.setOutput(1, listOf(3, 0))
        scheduler.advanceBy(3_000)
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNACKNOWLEDGED), faults)
        assertEquals(AckMode.REPLY, p.ackMode)
        assertTrue(traces.any { "did not answer the check either" in it })
    }

    @Test fun `a check answered as a different model ends the session`() {
        connect()
        model = "S"
        p.beginSession(1)
        p.setOutput(1, listOf(3, 0))
        scheduler.advanceBy(3_000)
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNACKNOWLEDGED), faults)
        assertEquals(AckMode.REPLY, p.ackMode)
    }

    @Test fun `an OK that arrives after the limit is a fault, never a reason to stop waiting for OK`() {
        connect()
        answersOk = true
        okLatencyMs = LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS + 100
        p.beginSession(1)
        p.setOutput(1, listOf(3, 0))
        scheduler.advanceBy(3_000)
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNACKNOWLEDGED), faults)
        assertEquals(AckMode.REPLY, p.ackMode)
        assertTrue(traces.any { "too slowly" in it })
    }

    @Test fun `a device that acknowledged and then falls silent ends the session without any check`() {
        connect()
        answersOk = true
        p.beginSession(1)
        p.setOutput(1, listOf(3, 3))
        scheduler.advanceBy(500)
        assertTrue(faults.isEmpty())
        answersOk = false
        p.setOutput(1, listOf(6, 6))
        scheduler.advanceBy(3_000)
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNACKNOWLEDGED), faults)
        assertEquals(AckMode.REPLY, p.ackMode)
        // No DeviceType check was sent after the motor commands.
        assertFalse(texts().contains("DeviceType;"))
    }

    @Test fun `a stop during the check is sent at once and nothing else follows`() {
        connect()
        p.beginSession(1)
        p.setOutput(1, listOf(4, 4))
        scheduler.advanceBy(WRITE_MS + LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS + 2)
        assertEquals("DeviceType;", texts().last())
        var result: StopConfirmation? = null
        p.stop { result = it }
        scheduler.advanceBy(10_000)
        assertTrue(faults.isEmpty())
        assertTrue(result != null)
        val afterCheck = texts().drop(texts().lastIndexOf("DeviceType;") + 1)
        assertTrue("only stops after the check: $afterCheck", afterCheck.all { it.endsWith(":0;") })
        assertTrue("Vibrate1:0;" in afterCheck && "Vibrate2:0;" in afterCheck)
        assertEquals(AckMode.REPLY, p.ackMode)
    }

    @Test fun `the learned mode lasts for the connection and check-ins run only during sessions`() {
        learnWriteOnly()
        p.stop {}
        scheduler.advanceBy(1_000)
        val idle = texts().size
        scheduler.advanceBy(5_000)
        assertEquals("no traffic between sessions", idle, texts().size)
        p.beginSession(2)
        p.setOutput(2, listOf(2, 2))
        scheduler.advanceBy(3_000)
        assertTrue(faults.isEmpty())
        assertEquals(AckMode.WRITE_ONLY, p.ackMode)
        // Learned once: no second check after an unanswered command.
        assertEquals(1, traces.count { "does not acknowledge motor commands" in it })
        assertTrue(texts().drop(idle).count { it == "DeviceType;" } >= 2)
    }

    @Test fun `identification never learns write-only and a device that acknowledges stays in reply mode`() {
        connect()
        answersOk = true
        var answer: String? = null
        p.query(LovenseQuery.DEVICE_TYPE) { answer = it }
        scheduler.advanceBy(100)
        assertEquals("P:37:FC2A9E1B2C3D", answer)
        p.beginSession(1)
        p.setOutput(1, listOf(5, 5))
        scheduler.advanceBy(5_000)
        assertEquals(AckMode.REPLY, p.ackMode)
        assertNull(modeChanges.firstOrNull())
        assertEquals(LinkDiagnostics.ACK_REPLY, p.diagnostics(null).acknowledgementMode)
        // No check-ins for a device that acknowledges.
        assertEquals(1, texts().count { it == "DeviceType;" })
    }

    private companion object {
        const val WRITE_MS = 10L
    }
}
