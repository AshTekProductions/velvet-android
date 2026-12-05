package app.velvet.bluetooth.lovense

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LovenseProtocolTest {
    @Test
    fun encodesVibrateWithinRangeOnly() {
        assertEquals("Vibrate:0;", String(LovenseProtocol.vibrate(0)))
        assertEquals("Vibrate:20;", String(LovenseProtocol.vibrate(20)))
        assertTrue(runCatching { LovenseProtocol.vibrate(21) }.isFailure)
        assertTrue(runCatching { LovenseProtocol.vibrate(-1) }.isFailure)
        assertEquals("Vibrate:0;", String(LovenseProtocol.STOP_COMMAND))
    }

    @Test
    fun parsesDeviceType() {
        val type = LovenseProtocol.parseDeviceType("S:11:0082059AD3BD")
        assertEquals("S", type?.identifier)
        assertEquals(11, type?.firmware)
        assertNull(LovenseProtocol.parseDeviceType("OK"))
        assertNull(LovenseProtocol.parseDeviceType(":11:abc"))
        assertNull(LovenseProtocol.parseDeviceType("S!:1"))
    }

    @Test
    fun parsesBattery() {
        assertEquals(85, LovenseProtocol.parseBattery("85"))
        assertEquals(85, LovenseProtocol.parseBattery("s85"))
        assertEquals(100, LovenseProtocol.parseBattery("100"))
        assertNull(LovenseProtocol.parseBattery("101"))
        assertNull(LovenseProtocol.parseBattery("OK"))
        assertNull(LovenseProtocol.parseBattery(""))
    }

    @Test
    fun serviceTableMatchesButtplugConfiguration() {
        val byService = LovenseProtocol.SERVICES.associateBy { it.service }
        val lush = byService["57300001-0023-4bd4-bbd5-a6920e4c5653"]
        assertNotNull(lush)
        assertEquals("57300002-0023-4bd4-bbd5-a6920e4c5653", lush!!.tx)
        assertEquals("57300003-0023-4bd4-bbd5-a6920e4c5653", lush.rx)
        val odd = byService["50300011-0023-4bd4-bbd5-a6920e4c5653"]
        assertEquals("50300012-0023-4bd4-bbd5-a6920e4c5653", odd!!.tx)
        assertEquals("50300013-0023-4bd4-bbd5-a6920e4c5653", odd.rx)
        val nordic = byService["6e400001-b5a3-f393-e0a9-e50e24dcca9e"]
        assertEquals("6e400003-b5a3-f393-e0a9-e50e24dcca9e", nordic!!.rx)
        assertEquals(LovenseProtocol.SERVICES.size, byService.size)
    }

    @Test
    fun onlySingleVibratorModelsAreSupported() {
        assertTrue("S" in LovenseProtocol.SUPPORTED_MODELS)
        assertTrue("Z" in LovenseProtocol.SUPPORTED_MODELS)
        // Multi-motor, rotating, pump and machine models must not be enabled.
        listOf("P", "A", "C", "B", "J", "OC", "F", "FS", "BA", "H", "EI").forEach {
            assertFalse("$it must not be supported", it in LovenseProtocol.SUPPORTED_MODELS)
        }
    }

    @Test
    fun recognisesAdvertisedNames() {
        assertTrue(LovenseProtocol.isAdvertisedName("LVS-Lush3"))
        assertTrue(LovenseProtocol.isAdvertisedName("LOVE-X"))
        assertFalse(LovenseProtocol.isAdvertisedName("Headphones"))
        assertFalse(LovenseProtocol.isAdvertisedName(null))
    }
}
