package app.velvet.bluetooth

/**
 * A local, plain-text record of one connection attempt: every stage, GATT
 * status, discovered service, identification request and raw reply. It is
 * kept in memory only (never written to disk or sent anywhere) and shown on
 * request so the person can copy it.
 *
 * Persistent identifiers are never recorded: the device address is left out,
 * and long hexadecimal runs in device replies (the serial number inside the
 * "DeviceType" reply) and anything shaped like a Bluetooth address are
 * replaced before they are stored.
 *
 * Used on the core scheduler thread only.
 */
class ConnectionLog(private val clock: () -> Long) {
    private val startedAt = clock()
    private val summary = LinkedHashMap<String, String>()
    private val events = ArrayList<String>()
    private var droppedEvents = 0

    /** The stage outcome code once the attempt has finished or failed. */
    var result: String? = null
        private set
    private var resultDetail: String? = null

    /** Sets (or replaces) one line of the summary, such as "Notifications". */
    fun note(key: String, value: String) {
        summary[key] = redact(value)
    }

    /**
     * Appends a timestamped event. Bounded: the first [HEAD_EVENTS] (the
     * connection and identification) are always kept, and after that only the
     * most recent events, so the end of a session is never lost.
     */
    fun event(text: String) {
        if (events.size >= MAX_EVENTS) {
            events.removeAt(HEAD_EVENTS)
            droppedEvents++
        }
        events += "+${clock() - startedAt} ms  ${redact(text)}"
    }

    /** Sets a summary line and records it as an event. */
    fun noteAndEvent(key: String, value: String) {
        note(key, value)
        event("$key: $value")
    }

    fun finish(code: String, detail: String) {
        result = code
        resultDetail = detail
        event("Result: $code - $detail")
    }

    fun render(header: List<String>): String = buildString {
        appendLine("Velvet connection report")
        appendLine("Kept on this phone only. The device address and serial number are not included.")
        appendLine()
        header.forEach { appendLine(redact(it)) }
        appendLine("Result: ${result ?: "in progress"}${resultDetail?.let { " - $it" } ?: ""}")
        appendLine()
        if (summary.isNotEmpty()) {
            appendLine("Stages")
            summary.forEach { (k, v) -> appendLine("  $k: $v") }
            appendLine()
        }
        appendLine("Events")
        events.forEachIndexed { i, e ->
            if (i == HEAD_EVENTS && droppedEvents > 0) appendLine("  ($droppedEvents events omitted here)")
            appendLine("  $e")
        }
    }

    companion object {
        const val MAX_EVENTS = 400

        /** Events from the start of the attempt that are always kept. */
        const val HEAD_EVENTS = 150

        private val ADDRESS = Regex("(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}")
        private val LONG_HEX = Regex("(?<![0-9A-Za-z-])[0-9A-Fa-f]{8,}(?![0-9A-Za-z-])")

        /**
         * Removes Bluetooth addresses and long hex runs (device serial
         * numbers). UUIDs are kept: they identify a protocol, not a device.
         */
        fun redact(text: String): String {
            val noAddress = ADDRESS.replace(text, "[address removed]")
            return LONG_HEX.replace(noAddress) { "[${it.value.length}-digit ID removed]" }
        }

        /** Bytes as readable text: printable ASCII as-is, anything else as \xNN. */
        fun printable(bytes: ByteArray): String = buildString {
            for (b in bytes) {
                val v = b.toInt() and 0xFF
                when {
                    v == '\\'.code -> append("\\\\")
                    v in 0x20..0x7E -> append(v.toChar())
                    else -> append("\\x%02X".format(v))
                }
            }
        }
    }
}
