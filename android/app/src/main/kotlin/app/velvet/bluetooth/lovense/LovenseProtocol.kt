package app.velvet.bluetooth.lovense

/**
 * Lovense BLE protocol definitions.
 *
 * Service/characteristic UUIDs and model identifiers are taken from the
 * Buttplug.io device configuration (BSD-3-Clause, Nonpolynomial Labs LLC),
 * crates/buttplug_server_device_config/device-config/protocols/lovense.yml.
 *
 * Commands are ASCII terminated by ';'. Velvet uses only:
 *  - "DeviceType;"           identify model, reply e.g. "S:11:0082059AD3BD;"
 *  - "Battery;"              reply e.g. "85;" (or "s85;" while running)
 *  - "Vibrate:N;"            single-motor models, N in 0..20, reply "OK;"
 *  - "Vibrate1:N;" / "Vibrate2:N;"  two-motor models, one command per motor
 *  - "Mply:N:N:0;"           Flexer firmware 3+ (vibrators, finger motion always 0)
 *
 * Which models may be controlled, and with which scheme, is decided only by
 * [LovenseModels] from the device's own DeviceType reply.
 */
object LovenseProtocol {
    const val PROTOCOL_ID = "lovense"
    const val MAX_VIBRATE_STEP = 20

    val DEVICE_TYPE_QUERY: ByteArray = "DeviceType;".toByteArray(Charsets.US_ASCII)
    val BATTERY_QUERY: ByteArray = "Battery;".toByteArray(Charsets.US_ASCII)

    /** Advertised-name prefixes used by Lovense devices. */
    val NAME_PREFIXES = listOf("LVS-", "LOVE-")

    /** Bluetooth SIG company identifier listed for Lovense advertisements. */
    const val MANUFACTURER_ID = 620

    data class ServiceUuids(val service: String, val tx: String, val rx: String)

    /** Known Lovense services. tx = write, rx = notify. */
    val SERVICES: List<ServiceUuids> = buildList {
        add(ServiceUuids(sig("fff0"), sig("fff2"), sig("fff1")))
        add(
            ServiceUuids(
                "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
                "6e400002-b5a3-f393-e0a9-e50e24dcca9e",
                "6e400003-b5a3-f393-e0a9-e50e24dcca9e",
            ),
        )
        val prefixed0024 = listOf("5030", "5a30")
        val prefixed0023 = listOf(
            "5730", "5030", "5330", "5a30", "4f30", "4230", "4330", "4c30", "4c41", "5630", "5830",
            "5230", "4630", "4a30", "4544", "4542", "5430", "4549", "4e30", "4541", "5130", "4546",
            "454c", "5530", "5344", "4830", "4653", "4241", "4341", "4f43", "455a", "5744", "414e",
            "5a41", "4342", "5142",
        )
        prefixed0024.forEach { add(lovenseService(it, "0001", "0024")) }
        prefixed0023.forEach { add(lovenseService(it, "0001", "0023")) }
        // One model family uses an "0011" base.
        add(lovenseService("5030", "0011", "0023"))
    }

    /**
     * The writes that set every vibration motor of [scheme] to [step]. Each write is
     * answered with "OK;". Stopping is the same list with step 0.
     */
    fun outputCommands(scheme: OutputScheme, step: Int): List<ByteArray> {
        require(step in 0..MAX_VIBRATE_STEP) { "step out of range" }
        fun ascii(s: String) = s.toByteArray(Charsets.US_ASCII)
        return when (scheme) {
            OutputScheme.SINGLE -> listOf(ascii("Vibrate:$step;"))
            OutputScheme.DUAL -> listOf(ascii("Vibrate1:$step;"), ascii("Vibrate2:$step;"))
            OutputScheme.FLEXER_MPLY -> listOf(ascii("Mply:$step:$step:0;"))
        }
    }

    fun stopCommands(scheme: OutputScheme): List<ByteArray> = outputCommands(scheme, 0)

    /** Independently addressable vibration channels of [scheme]. */
    fun channelCount(scheme: OutputScheme): Int = when (scheme) {
        OutputScheme.SINGLE -> 1
        OutputScheme.DUAL, OutputScheme.FLEXER_MPLY -> 2
    }

    /** One write and the channels (with the values) it sets. Answered by "OK;". */
    class PlannedWrite(val bytes: ByteArray, val channels: IntArray, val values: IntArray) {
        val text: String get() = String(bytes, Charsets.US_ASCII)
    }

    /**
     * The next write needed to bring the device from [confirmed] (-1 = unknown)
     * to [wanted], or null if nothing differs. Channels already at their value
     * are never rewritten, so an unchanged motor costs no Bluetooth traffic.
     */
    fun nextWrite(scheme: OutputScheme, wanted: IntArray, confirmed: IntArray): PlannedWrite? {
        val n = channelCount(scheme)
        require(wanted.size == n && confirmed.size == n) { "frame size mismatch" }
        wanted.forEach { require(it in 0..MAX_VIBRATE_STEP) { "step out of range" } }
        fun ascii(s: String) = s.toByteArray(Charsets.US_ASCII)
        return when (scheme) {
            OutputScheme.SINGLE ->
                if (wanted[0] == confirmed[0]) null
                else PlannedWrite(ascii("Vibrate:${wanted[0]};"), intArrayOf(0), intArrayOf(wanted[0]))
            OutputScheme.DUAL -> {
                val i = (0 until n).firstOrNull { wanted[it] != confirmed[it] } ?: return null
                PlannedWrite(ascii("Vibrate${i + 1}:${wanted[i]};"), intArrayOf(i), intArrayOf(wanted[i]))
            }
            OutputScheme.FLEXER_MPLY ->
                if (wanted.contentEquals(confirmed)) null
                // One packet always carries both vibrators; finger motion is always 0.
                else PlannedWrite(ascii("Mply:${wanted[0]}:${wanted[1]}:0;"), intArrayOf(0, 1), wanted.copyOf())
        }
    }

    /** The writes that stop every channel, each with the channels it covers. */
    fun stopWrites(scheme: OutputScheme): List<PlannedWrite> {
        val n = channelCount(scheme)
        val unknown = IntArray(n) { -1 }
        return when (scheme) {
            OutputScheme.DUAL -> List(n) { i ->
                PlannedWrite("Vibrate${i + 1}:0;".toByteArray(Charsets.US_ASCII), intArrayOf(i), intArrayOf(0))
            }
            else -> listOf(nextWrite(scheme, IntArray(n), unknown)!!)
        }
    }

    fun vibrate(step: Int): ByteArray {
        require(step in 0..MAX_VIBRATE_STEP) { "step out of range" }
        return "Vibrate:$step;".toByteArray(Charsets.US_ASCII)
    }

    fun isAdvertisedName(name: String?): Boolean =
        name != null && NAME_PREFIXES.any { name.startsWith(it) }

    fun isKnownService(uuid: String): Boolean = SERVICES.any { it.service.equals(uuid, ignoreCase = true) }

    data class DeviceType(val identifier: String, val firmware: Int?)

    /** Parse a DeviceType reply such as "S:11:0082059AD3BD". Returns null if malformed. */
    fun parseDeviceType(line: String): DeviceType? {
        val parts = line.trim().split(':')
        if (parts.size < 2) return null
        val id = parts[0]
        if (id.isEmpty() || id.length > 6 || !id.all { it.isLetterOrDigit() }) return null
        return DeviceType(id, parts[1].toIntOrNull())
    }

    /** Parse a battery reply such as "85" or "s85". Returns null if not a battery reply. */
    fun parseBattery(line: String): Int? {
        val body = line.trim().removePrefix("s")
        if (body.isEmpty() || body.length > 3 || !body.all { it.isDigit() }) return null
        return body.toInt().takeIf { it in 0..100 }
    }

    fun isOk(line: String): Boolean = line.trim() == "OK"

    private fun sig(short: String) = "0000$short-0000-1000-8000-00805f9b34fb"

    private fun lovenseService(prefix: String, base: String, family: String): ServiceUuids {
        val baseValue = base.toInt(16)
        fun uuid(offset: Int) = "%s%04x-%s-4bd4-bbd5-a6920e4c5653".format(prefix, baseValue + offset, family)
        return ServiceUuids(uuid(0), uuid(1), uuid(2))
    }
}
