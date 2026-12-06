package app.velvet.bluetooth.lovense

import app.velvet.core.StopConfirmation
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Frame output, fault policy and link diagnostics of the command pipeline. */
class FramePipelineTest {
    private val scheduler = ManualScheduler()
    private val written = mutableListOf<String>()
    private val faults = mutableListOf<String>()
    private var acceptWrites = true
    private val pipeline = LovenseCommandPipeline(
        scheduler,
        { bytes ->
            if (acceptWrites) written += String(bytes, Charsets.US_ASCII)
            acceptWrites
        },
        onUnsolicitedBattery = {},
        onOutputFault = { faults += it },
    )

    private fun ok(afterMs: Long = 0) {
        pipeline.onWriteComplete(true)
        if (afterMs > 0) scheduler.advanceBy(afterMs)
        pipeline.onNotification("OK;".toByteArray())
    }

    /** Answers every write with "OK;" until the stop resolves (both passes). */
    private fun driveStop(result: () -> StopConfirmation?) {
        repeat(12) {
            if (result() != null) return
            ok()
            scheduler.advanceBy(LovenseCommandPipeline.STOP_RETRY_BACKOFF_MS)
        }
    }

    private fun dual() {
        pipeline.outputScheme = OutputScheme.DUAL
        pipeline.beginSession(1)
    }

    // ---- Planner ----

    @Test fun `planner writes only differing channels`() {
        val w = LovenseProtocol.nextWrite(OutputScheme.DUAL, intArrayOf(5, 9), intArrayOf(5, 3))!!
        assertEquals("Vibrate2:9;", w.text)
        assertNull(LovenseProtocol.nextWrite(OutputScheme.DUAL, intArrayOf(5, 9), intArrayOf(5, 9)))
        assertNull(LovenseProtocol.nextWrite(OutputScheme.SINGLE, intArrayOf(4), intArrayOf(4)))
        assertEquals("Mply:2:7:0;", LovenseProtocol.nextWrite(OutputScheme.FLEXER_MPLY, intArrayOf(2, 7), intArrayOf(2, 6))!!.text)
    }

    @Test fun `stop writes cover every channel`() {
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;"), LovenseProtocol.stopWrites(OutputScheme.DUAL).map { it.text })
        assertEquals(listOf("Vibrate:0;"), LovenseProtocol.stopWrites(OutputScheme.SINGLE).map { it.text })
        assertEquals(listOf("Mply:0:0:0;"), LovenseProtocol.stopWrites(OutputScheme.FLEXER_MPLY).map { it.text })
    }

    // ---- Independent channels ----

    @Test fun `channels carry independent values`() {
        dual()
        pipeline.setOutput(1, listOf(3, 11))
        ok()
        ok()
        assertEquals(listOf("Vibrate1:3;", "Vibrate2:11;"), written)
        pipeline.setOutput(1, listOf(3, 12)) // only motor 2 changed
        ok()
        assertEquals("Vibrate2:12;", written.last())
        assertEquals(3, written.size)
        assertEquals(listOf(3, 12), pipeline.confirmedFrame().toList())
    }

    @Test fun `a frame of the wrong size is refused`() {
        dual()
        pipeline.setOutput(1, listOf(5))
        assertTrue(written.isEmpty())
        assertEquals(1, pipeline.rejectedStaleCommands)
    }

    @Test fun `the first frame of a session is always sent in full`() {
        dual()
        pipeline.setOutput(1, listOf(0, 0))
        ok(); ok()
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;"), written)
    }

    // ---- Rapid inputs and obsolete commands ----

    @Test fun `rapid repeated inputs collapse to the newest frame`() {
        dual()
        pipeline.setOutput(1, listOf(1, 1))
        repeat(200) { pipeline.setOutput(1, listOf(it % 20, (it * 7) % 20)) }
        ok(); ok(); ok(); ok()
        // First write of the first frame, then only the newest frame.
        assertEquals("Vibrate1:1;", written.first())
        assertEquals(listOf(199 % 20, (199 * 7) % 20), pipeline.confirmedFrame().toList())
        assertTrue("bounded traffic: ${written.size}", written.size <= 3)
        assertTrue(pipeline.diagnostics(null).supersededFrames >= 199)
    }

    @Test fun `queue depth stays bounded under load`() {
        dual()
        repeat(1_000) { pipeline.setOutput(1, listOf(it % 20, it % 20)) }
        repeat(10) { pipeline.query(LovenseQuery.BATTERY) {} }
        assertTrue(pipeline.diagnostics(null).queueDepth <= 2 + LovenseCommandPipeline.MAX_QUEUED_QUERIES)
    }

    // ---- Fault policy ----

    @Test fun `an unacknowledged output command is a fault, reported once`() {
        dual()
        pipeline.setOutput(1, listOf(5, 5))
        pipeline.onWriteComplete(true) // Vibrate1 written, never answered
        scheduler.advanceBy(LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS)
        // Nothing has ever been acknowledged, so the device is asked whether it
        // still answers at all (see AckModePipelineTest). It does not.
        assertEquals(listOf("Vibrate1:5;", "DeviceType;"), written)
        assertTrue(faults.isEmpty())
        pipeline.onWriteComplete(true)
        scheduler.advanceBy(LovenseCommandPipeline.QUERY_REPLY_TIMEOUT_MS)
        assertEquals(listOf(LovenseCommandPipeline.FAULT_UNACKNOWLEDGED), faults)
        // Output is refused from now on; nothing more is sent.
        pipeline.setOutput(1, listOf(9, 9))
        scheduler.advanceBy(5_000)
        assertEquals(listOf("Vibrate1:5;", "DeviceType;"), written)
        assertEquals(1, faults.size)
        val d = pipeline.diagnostics(7)
        assertTrue(d.outputFaulted)
        assertEquals(1L, d.acknowledgementFailures)
        assertEquals(7, d.firmware)
    }

    @Test fun `a fault on the second motor still lets the stop reach both`() {
        dual()
        pipeline.setOutput(1, listOf(5, 5))
        ok()
        pipeline.onWriteComplete(true) // Vibrate2:5 unanswered
        scheduler.advanceBy(LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS)
        assertEquals(1, faults.size)
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        assertEquals("Vibrate1:0;", written.last())
        driveStop { result }
        assertEquals(StopConfirmation.ACKNOWLEDGED, result)
        assertTrue(written.containsAll(listOf("Vibrate1:0;", "Vibrate2:0;")))
    }

    @Test fun `a write the radio cannot start is a fault`() {
        dual()
        acceptWrites = false
        pipeline.setOutput(1, listOf(5, 5))
        assertEquals(listOf(LovenseCommandPipeline.FAULT_WRITE_FAILED), faults)
        assertEquals(1L, pipeline.diagnostics(null).writeFailures)
    }

    @Test fun `a slow acknowledgement inside the limit is fine and its latency is measured`() {
        dual()
        pipeline.setOutput(1, listOf(5, 5))
        ok(afterMs = 700)
        ok(afterMs = 300)
        assertTrue(faults.isEmpty())
        val d = pipeline.diagnostics(null)
        assertEquals(300L, d.lastAckLatencyMs)
        assertEquals(700L, d.maxAckLatencyMs)
        assertEquals(2L, d.acknowledgedCommands)
    }

    @Test fun `faults are not reported outside a session`() {
        pipeline.outputScheme = OutputScheme.DUAL
        pipeline.query(LovenseQuery.BATTERY) {}
        pipeline.onWriteComplete(true)
        scheduler.advanceBy(5_000)
        assertTrue(faults.isEmpty())
    }

    @Test fun `a new session clears the fault and resends everything`() {
        dual()
        pipeline.setOutput(1, listOf(5, 5))
        pipeline.onWriteComplete(true)
        scheduler.advanceBy(LovenseCommandPipeline.LEVEL_REPLY_TIMEOUT_MS)
        var stopped: StopConfirmation? = null
        pipeline.stop { stopped = it }
        driveStop { stopped }
        assertEquals(StopConfirmation.ACKNOWLEDGED, stopped)
        pipeline.beginSession(2)
        written.clear()
        pipeline.setOutput(2, listOf(4, 4))
        ok(); ok()
        assertEquals(listOf("Vibrate1:4;", "Vibrate2:4;"), written)
        assertFalse(pipeline.diagnostics(null).outputFaulted)
    }

    // ---- Stale commands after a session ----

    @Test fun `a stop with frames pending sends nothing stale, ever`() {
        dual()
        pipeline.setOutput(1, listOf(8, 8))
        pipeline.setOutput(1, listOf(9, 9)) // pending behind the in-flight write
        var result: StopConfirmation? = null
        pipeline.stop { result = it }
        ok(afterMs = 40) // in-flight Vibrate1:8 completes; its OK is late
        repeat(6) { ok(afterMs = 40) }
        scheduler.advanceBy(10_000)
        pipeline.setOutput(1, listOf(9, 9)) // old token after stop
        val afterFirst = written.drop(1)
        assertTrue("only stop commands after the first write: $afterFirst", afterFirst.all { it.endsWith(":0;") })
        assertTrue(result != null)
    }
}
