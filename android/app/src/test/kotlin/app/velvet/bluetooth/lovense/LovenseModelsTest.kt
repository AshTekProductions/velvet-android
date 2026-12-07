package app.velvet.bluetooth.lovense

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LovenseModelsTest {
    private fun match(id: String, firmware: Int? = 11) =
        LovenseModels.match(LovenseProtocol.DeviceType(id, firmware))

    private fun supported(id: String, firmware: Int? = 11): ModelMatch.Supported {
        val m = match(id, firmware)
        assertTrue("$id should be supported but was $m", m is ModelMatch.Supported)
        return m as ModelMatch.Supported
    }

    @Test fun `Lovense Edge (P) is now supported as a two-motor model`() {
        val edge = supported("P").model
        assertEquals("Lovense Edge", edge.name)
        assertEquals(OutputScheme.DUAL, edge.scheme)
        assertEquals(2, edge.vibrationMotors)
        assertTrue("Edge 2" in edge.alsoCovers)
    }

    @Test fun `every requested model resolves with the evidenced scheme`() {
        val expected = mapOf(
            "S" to OutputScheme.SINGLE, // Lush, Lush 2
            "AN" to OutputScheme.SINGLE, // Lush Anal
            "Z" to OutputScheme.SINGLE, // Hush, Hush 2
            "P" to OutputScheme.DUAL, // Edge, Edge 2
            "J" to OutputScheme.DUAL, // Dolce
            "EL" to OutputScheme.SINGLE, // Ridge (vibration only)
            "X" to OutputScheme.SINGLE, // Ferri
        )
        expected.forEach { (id, scheme) -> assertEquals(id, scheme, supported(id).model.scheme) }
        assertEquals(OutputScheme.FLEXER_MPLY, supported("EI", firmware = 3).model.scheme)
    }

    @Test fun `every model supported in 1_1_1 is still supported, unchanged`() {
        listOf("L", "S", "Z", "W", "O", "V", "CA", "X", "R", "ED", "EZ", "T", "Q", "SD").forEach {
            val m = supported(it).model
            assertEquals(it, OutputScheme.SINGLE, m.scheme)
            assertEquals(1, m.vibrationMotors)
        }
    }

    @Test fun `Flexer needs firmware 3 or later and is otherwise never commanded`() {
        assertTrue(match("EI", firmware = 2) is ModelMatch.NotControlled)
        assertTrue(match("EI", firmware = null) is ModelMatch.NotControlled)
        assertTrue(match("EI", firmware = 3) is ModelMatch.Supported)
        assertTrue(match("EI", firmware = 7) is ModelMatch.Supported)
    }

    @Test fun `identifiers match exactly - no prefixes, case folding or guessing`() {
        assertTrue(match("p") is ModelMatch.Unknown)
        assertTrue(match("PX") is ModelMatch.Unknown)
        assertTrue(match("Edge") is ModelMatch.Unknown)
        assertTrue(match("EI-FW3") is ModelMatch.Unknown)
        assertTrue(match("QQ") is ModelMatch.Unknown)
        assertEquals("QQ", (match("QQ") as ModelMatch.Unknown).identifier)
    }

    @Test fun `motorised, pump and unreviewed models are never controlled`() {
        listOf("F", "FS", "H", "BA", "WD", "EA", "B").forEach {
            val m = match(it)
            assertTrue("$it", m is ModelMatch.NotControlled)
            assertEquals(it, CompatibilityStatus.UNSUPPORTED, (m as ModelMatch.NotControlled).model.status)
        }
        listOf("A", "C", "CB", "N", "EB", "OC", "U", "ZA").forEach {
            val m = match(it)
            assertTrue("$it", m is ModelMatch.NotControlled)
            assertEquals(it, CompatibilityStatus.UNDER_INVESTIGATION, (m as ModelMatch.NotControlled).model.status)
        }
        assertEquals("Lovense Nora", (match("C") as ModelMatch.NotControlled).model.name)
    }

    @Test fun `models without a published identifier are listed as under investigation`() {
        listOf("Lovense Glint", "Lovense Lush Mini").forEach { name ->
            val m = LovenseModels.ALL.single { it.name == name }
            assertNull(m.identifier)
            assertNull(m.scheme)
            assertEquals(CompatibilityStatus.UNDER_INVESTIGATION, m.status)
            assertFalse(m.controllable)
        }
    }

    @Test fun `only the Edge is hardware validated, from the physical stop checks`() {
        // Change only when a model has been controlled and stopped on real hardware.
        assertEquals(
            listOf("P"),
            LovenseModels.ALL.filter { it.status == CompatibilityStatus.HARDWARE_VALIDATED }.map { it.identifier },
        )
    }

    @Test fun `registry is consistent`() {
        val ids = LovenseModels.ALL.mapNotNull { it.identifier }
        assertEquals("identifiers are unique", ids.size, ids.toSet().size)
        LovenseModels.ALL.filter { it.controllable }.forEach {
            val expectedMotors = when (it.scheme) {
                OutputScheme.SINGLE -> 1
                OutputScheme.DUAL, OutputScheme.FLEXER_MPLY -> 2
                null -> 0
            }
            assertEquals(it.name, expectedMotors, it.vibrationMotors)
        }
        LovenseModels.ALL.filter { !it.controllable }.forEach { assertNull(it.name, it.scheme) }
    }

    @Test fun `scheme commands match the Buttplug implementation`() {
        fun cmds(s: OutputScheme, n: Int) = LovenseProtocol.outputCommands(s, n).map { String(it) }
        assertEquals(listOf("Vibrate:7;"), cmds(OutputScheme.SINGLE, 7))
        assertEquals(listOf("Vibrate1:7;", "Vibrate2:7;"), cmds(OutputScheme.DUAL, 7))
        assertEquals(listOf("Mply:7:7:0;"), cmds(OutputScheme.FLEXER_MPLY, 7))
        assertEquals(listOf("Vibrate1:0;", "Vibrate2:0;"), LovenseProtocol.stopCommands(OutputScheme.DUAL).map { String(it) })
        assertEquals(listOf("Mply:0:0:0;"), LovenseProtocol.stopCommands(OutputScheme.FLEXER_MPLY).map { String(it) })
        OutputScheme.entries.forEach { s ->
            assertTrue(runCatching { LovenseProtocol.outputCommands(s, 21) }.isFailure)
            assertTrue(runCatching { LovenseProtocol.outputCommands(s, -1) }.isFailure)
            // Finger motion / rotation are never commanded above zero.
            cmds(s, 20).forEach { c -> assertFalse(c.startsWith("Rotate") || c.startsWith("RotateChange")) }
        }
        assertTrue(cmds(OutputScheme.FLEXER_MPLY, 20).single().endsWith(":0;"))
    }
}
