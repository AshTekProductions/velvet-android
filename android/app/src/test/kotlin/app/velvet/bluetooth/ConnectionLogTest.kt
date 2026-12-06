package app.velvet.bluetooth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ConnectionLogTest {
    private var now = 0L
    private val log = ConnectionLog { now }

    @Test
    fun serialNumberInDeviceTypeReplyIsRemoved() {
        log.event("RX (18 bytes) \"P:37:FC2A9E1B2C3D;\"")
        val report = log.render(emptyList())
        assertFalse(report.contains("FC2A9E1B2C3D"))
        assertTrue(report.contains("\"P:37:[12-digit ID removed];\""))
    }

    @Test
    fun bluetoothAddressesAreRemovedEverywhere() {
        log.note("Device", "C4:4F:33:12:AB:9E")
        log.event("Connecting to c4-4f-33-12-ab-9e")
        val report = log.render(listOf("Header C4:4F:33:12:AB:9E"))
        assertFalse(report.contains("33:12", ignoreCase = true))
        assertFalse(report.contains("33-12", ignoreCase = true))
    }

    @Test
    fun uuidsAreKept() {
        val uuid = "5a300001-0023-4bd4-bbd5-a6920e4c5653"
        log.event("Service $uuid")
        log.event("Service 6e400001-b5a3-f393-e0a9-e50e24dcca9e")
        val report = log.render(emptyList())
        assertTrue(report.contains(uuid))
        assertTrue(report.contains("6e400001-b5a3-f393-e0a9-e50e24dcca9e"))
    }

    @Test
    fun printableEscapesNonAscii() {
        assertEquals("OK;\\x00\\x0A", ConnectionLog.printable(byteArrayOf(79, 75, 59, 0, 10)))
    }

    @Test
    fun eventsAreTimestampedAndBounded() {
        now = 120
        log.event("first")
        repeat(ConnectionLog.MAX_EVENTS + 5) { log.event("e$it") }
        val report = log.render(emptyList())
        assertTrue(report.contains("+120 ms  first"))
        // The start is kept, the middle is dropped, and the newest event survives.
        assertTrue(report.contains("  e${ConnectionLog.HEAD_EVENTS - 2}\n") || report.contains("  e${ConnectionLog.HEAD_EVENTS - 2}\r\n"))
        assertTrue(report.contains("(6 events omitted here)"))
        assertTrue(report.contains("  e${ConnectionLog.MAX_EVENTS + 4}"))
        assertEquals(ConnectionLog.MAX_EVENTS, report.lines().count { it.contains(" ms  ") })
    }

    @Test
    fun resultIsShownWithItsReason() {
        log.finish("IDENTIFY_NO_REPLY", "The device did not answer")
        assertTrue(log.render(emptyList()).contains("Result: IDENTIFY_NO_REPLY - The device did not answer"))
    }
}
