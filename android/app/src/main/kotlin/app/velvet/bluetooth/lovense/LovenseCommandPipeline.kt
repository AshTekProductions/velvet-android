package app.velvet.bluetooth.lovense

import app.velvet.core.Cancellable
import app.velvet.core.Scheduler
import app.velvet.core.StopConfirmation

/** Byte transport for the pipeline: a GATT characteristic in production, a fake in tests. */
fun interface LovenseTransport {
    /** Begin writing [bytes]. Returns false if the write could not be started. */
    fun write(bytes: ByteArray): Boolean
}

enum class LovenseQuery { DEVICE_TYPE, BATTERY }

/**
 * Serialises Lovense commands over one characteristic (Android allows one
 * outstanding GATT operation) and correlates replies.
 *
 * A level or a stop may need several writes (one per motor on two-motor
 * models, see [OutputScheme]); each write is answered by its own "OK;".
 *
 * Guarantees:
 *  - Stop has absolute priority. It drops queued output and queries, preempts
 *    an in-flight command as soon as the radio allows, and retries each part.
 *  - A stop is reported ACKNOWLEDGED only if every part was acknowledged;
 *    COMMAND_SENT if every part was written but not all acknowledged;
 *    otherwise UNCONFIRMED. Never more than the evidence supports.
 *  - Output is coalesced: only the newest requested level is ever sent.
 *  - Output is gated by a session token; stop revokes it, so a stale level can
 *    never be written after a stop.
 *  - Queues are bounded and every operation completes within a bounded time.
 *
 * Must be used on the [Scheduler] thread.
 */
class LovenseCommandPipeline(
    private val scheduler: Scheduler,
    private val transport: LovenseTransport,
    private val onUnsolicitedBattery: (Int) -> Unit,
) {
    private enum class Kind { LEVEL, QUERY, STOP }

    private class InFlight(
        val kind: Kind,
        val query: LovenseQuery?,
        val step: Int,
        val part: Int = 0,
        val parts: Int = 1,
        var writeDone: Boolean = false,
        var timeout: Cancellable? = null,
    ) {
        val isLastPart: Boolean get() = part == parts - 1
    }

    private class PendingQuery(val query: LovenseQuery, val callback: (String?) -> Unit)

    /**
     * Command scheme of the identified model. Set once after identification;
     * before that, only identification and battery queries are ever sent.
     */
    var outputScheme: OutputScheme? = null

    private var acceptedToken = NO_TOKEN
    private var pendingLevel: Int? = null
    private var sentLevel: Int? = null

    /** Level whose parts are currently being written, and the next part to write. */
    private var sequenceStep: Int? = null
    private var sequencePart = 0

    private val queries = ArrayDeque<PendingQuery>()
    private var activeQuery: PendingQuery? = null
    private var inFlight: InFlight? = null
    private val stopCallbacks = mutableListOf<(StopConfirmation) -> Unit>()
    private var stopRequested = false
    private var stopCommands: List<ByteArray> = emptyList()
    private var stopPart = 0
    private var stopPartAttempts = 0
    private var stopWritten = BooleanArray(0)
    private var stopAcked = BooleanArray(0)
    private val rxBuffer = StringBuilder()
    private var discardingLine = false
    private var closed = false

    /** "OK" replies still owed by commands we stopped waiting for. */
    private var unansweredOk = 0

    /** Count of output requests rejected because their token was stale. Exposed for tests. */
    var rejectedStaleCommands: Int = 0
        private set

    /** The level every motor was last set to, or null if unknown or mixed. */
    val lastSentLevel: Int? get() = sentLevel

    fun beginSession(token: Long) {
        require(token != NO_TOKEN)
        acceptedToken = token
        unansweredOk = 0
    }

    fun setLevel(token: Long, step: Int) {
        if (closed || stopRequested || token == NO_TOKEN || token != acceptedToken || outputScheme == null) {
            rejectedStaleCommands++
            return
        }
        pendingLevel = step.coerceIn(0, LovenseProtocol.MAX_VIBRATE_STEP)
        pump()
    }

    fun query(query: LovenseQuery, callback: (String?) -> Unit) {
        if (closed || stopRequested || queries.size >= MAX_QUEUED_QUERIES) {
            callback(null)
            return
        }
        queries.addLast(PendingQuery(query, callback))
        pump()
    }

    fun stop(onComplete: (StopConfirmation) -> Unit) {
        acceptedToken = NO_TOKEN
        pendingLevel = null
        sequenceStep = null
        val scheme = outputScheme
        if (closed || scheme == null) {
            // Never send speculative commands to an unidentified device.
            onComplete(StopConfirmation.UNCONFIRMED)
            return
        }
        stopCallbacks += onComplete
        if (stopRequested) return
        stopRequested = true
        stopCommands = LovenseProtocol.stopCommands(scheme)
        stopPart = 0
        stopPartAttempts = 0
        stopWritten = BooleanArray(stopCommands.size)
        stopAcked = BooleanArray(stopCommands.size)
        failQueries()
        val current = inFlight
        if (current != null && current.kind != Kind.STOP && current.writeDone) {
            // The radio is free; abandon waiting for this reply and stop now.
            abandonInFlight()
        }
        pump()
    }

    /** Called by the transport when the outstanding write finishes. */
    fun onWriteComplete(success: Boolean) {
        val current = inFlight ?: return
        current.writeDone = true
        current.timeout?.cancel()
        if (!success) {
            inFlight = null
            when (current.kind) {
                Kind.STOP -> retryOrAdvanceStop()
                Kind.QUERY -> completeActiveQuery(null)
                Kind.LEVEL -> {
                    // State of the motors is now unknown; the next request resends everything.
                    sentLevel = null
                    sequenceStep = null
                }
            }
            pump()
            return
        }
        when (current.kind) {
            Kind.LEVEL -> sentLevel = if (current.isLastPart) current.step else null
            Kind.STOP -> stopWritten[current.part] = true
            Kind.QUERY -> Unit
        }
        if (stopRequested && current.kind != Kind.STOP) {
            abandonInFlight()
            pump()
            return
        }
        current.timeout = scheduler.postDelayed(replyTimeoutFor(current.kind)) { onReplyTimeout(current) }
    }

    /** Called by the transport for each notification payload. */
    fun onNotification(bytes: ByteArray) {
        for (b in bytes) {
            val c = (b.toInt() and 0xFF).toChar()
            if (c == ';') {
                val line = rxBuffer.toString()
                rxBuffer.setLength(0)
                if (discardingLine) discardingLine = false else onLine(line)
            } else if (discardingLine) {
                continue
            } else if (rxBuffer.length < MAX_LINE_LENGTH) {
                rxBuffer.append(c)
            } else {
                // Malformed stream: drop everything up to the next terminator.
                rxBuffer.setLength(0)
                discardingLine = true
            }
        }
    }

    /** Link lost or closed: complete everything with failure. */
    fun close() {
        if (closed) return
        closed = true
        acceptedToken = NO_TOKEN
        pendingLevel = null
        sequenceStep = null
        inFlight?.timeout?.cancel()
        inFlight = null
        failQueries()
        completeActiveQuery(null)
        if (stopRequested) finishStop(stopResult())
    }

    private fun onLine(line: String) {
        val current = inFlight
        if (LovenseProtocol.isOk(line) && unansweredOk > 0 && current?.kind != Kind.LEVEL) {
            // A late reply to an earlier command. Never let it count as a stop
            // acknowledgement: being conservative here only ever under-reports.
            unansweredOk--
            return
        }
        if (current != null && current.writeDone && matches(current, line)) {
            current.timeout?.cancel()
            inFlight = null
            when (current.kind) {
                Kind.STOP -> {
                    stopAcked[current.part] = true
                    advanceStop()
                }
                Kind.QUERY -> completeActiveQuery(line)
                Kind.LEVEL -> levelPartDone(current)
            }
            pump()
            return
        }
        LovenseProtocol.parseBattery(line)?.let(onUnsolicitedBattery)
    }

    private fun matches(current: InFlight, line: String): Boolean = when (current.kind) {
        Kind.LEVEL, Kind.STOP -> LovenseProtocol.isOk(line)
        Kind.QUERY -> when (current.query) {
            LovenseQuery.DEVICE_TYPE -> LovenseProtocol.parseDeviceType(line) != null
            LovenseQuery.BATTERY -> LovenseProtocol.parseBattery(line) != null
            null -> false
        }
    }

    private fun onReplyTimeout(current: InFlight) {
        if (inFlight !== current) return
        inFlight = null
        when (current.kind) {
            Kind.STOP -> {
                if (current.writeDone) noteUnansweredOk()
                retryOrAdvanceStop()
            }
            Kind.QUERY -> completeActiveQuery(null)
            Kind.LEVEL -> if (current.writeDone) {
                noteUnansweredOk()
                levelPartDone(current)
            } else {
                sentLevel = null
                sequenceStep = null
            }
        }
        pump()
    }

    private fun levelPartDone(current: InFlight) {
        if (sequenceStep != current.step) return
        if (current.isLastPart) {
            sequenceStep = null
        } else {
            sequencePart = current.part + 1
        }
    }

    private fun noteUnansweredOk() {
        if (unansweredOk < MAX_UNANSWERED_TRACKED) unansweredOk++
    }

    private fun pump() {
        if (closed || inFlight != null) return
        if (stopRequested) {
            if (stopCallbacks.isNotEmpty() && stopPart < stopCommands.size) {
                send(InFlight(Kind.STOP, null, 0, stopPart, stopCommands.size), stopCommands[stopPart])
            }
            return
        }
        val scheme = outputScheme
        val requested = pendingLevel
        if (requested != null && scheme != null) {
            pendingLevel = null
            if (requested != sequenceStep && !(sequenceStep == null && requested == sentLevel)) {
                // A newer level replaces any half-written one, starting from the first motor.
                sequenceStep = requested
                sequencePart = 0
            }
        }
        val step = sequenceStep
        if (step != null && scheme != null) {
            val commands = LovenseProtocol.outputCommands(scheme, step)
            send(InFlight(Kind.LEVEL, null, step, sequencePart, commands.size), commands[sequencePart])
            return
        }
        val next = queries.removeFirstOrNull() ?: return
        activeQuery = next
        val bytes = when (next.query) {
            LovenseQuery.DEVICE_TYPE -> LovenseProtocol.DEVICE_TYPE_QUERY
            LovenseQuery.BATTERY -> LovenseProtocol.BATTERY_QUERY
        }
        send(InFlight(Kind.QUERY, next.query, 0), bytes)
    }

    private fun send(command: InFlight, bytes: ByteArray) {
        if (command.kind == Kind.STOP) stopPartAttempts++
        inFlight = command
        val started = try {
            transport.write(bytes)
        } catch (e: SecurityException) {
            false
        }
        if (!started) {
            onWriteComplete(false)
            return
        }
        if (inFlight === command && !command.writeDone) {
            command.timeout = scheduler.postDelayed(WRITE_TIMEOUT_MS) {
                if (inFlight === command && !command.writeDone) onWriteComplete(false)
            }
        }
    }

    /** The current stop part failed or went unanswered: retry it, or move on. */
    private fun retryOrAdvanceStop() {
        if (stopPartAttempts < MAX_STOP_ATTEMPTS) {
            pump()
        } else {
            advanceStop()
        }
    }

    private fun advanceStop() {
        stopPart++
        stopPartAttempts = 0
        if (stopPart >= stopCommands.size) finishStop(stopResult()) else pump()
    }

    private fun stopResult(): StopConfirmation = when {
        stopAcked.isNotEmpty() && stopAcked.all { it } -> StopConfirmation.ACKNOWLEDGED
        stopWritten.isNotEmpty() && stopWritten.all { it } -> StopConfirmation.COMMAND_SENT
        else -> StopConfirmation.UNCONFIRMED
    }

    private fun finishStop(result: StopConfirmation) {
        if (!stopRequested) return
        stopRequested = false
        if (result != StopConfirmation.UNCONFIRMED) sentLevel = 0
        val callbacks = stopCallbacks.toList()
        stopCallbacks.clear()
        callbacks.forEach { it(result) }
    }

    private fun abandonInFlight() {
        val current = inFlight ?: return
        current.timeout?.cancel()
        inFlight = null
        when (current.kind) {
            Kind.QUERY -> completeActiveQuery(null)
            Kind.LEVEL -> if (current.writeDone) noteUnansweredOk()
            Kind.STOP -> Unit
        }
    }

    private fun completeActiveQuery(reply: String?) {
        val q = activeQuery ?: return
        activeQuery = null
        q.callback(reply)
    }

    private fun failQueries() {
        while (queries.isNotEmpty()) queries.removeFirst().callback(null)
    }

    private fun replyTimeoutFor(kind: Kind): Long = when (kind) {
        Kind.LEVEL -> LEVEL_REPLY_TIMEOUT_MS
        Kind.QUERY -> QUERY_REPLY_TIMEOUT_MS
        Kind.STOP -> STOP_REPLY_TIMEOUT_MS
    }

    companion object {
        const val NO_TOKEN = 0L
        const val MAX_QUEUED_QUERIES = 4

        /** Attempts per stop part (each motor's stop is retried independently). */
        const val MAX_STOP_ATTEMPTS = 2
        const val WRITE_TIMEOUT_MS = 1_000L
        const val LEVEL_REPLY_TIMEOUT_MS = 250L
        const val QUERY_REPLY_TIMEOUT_MS = 500L
        const val STOP_REPLY_TIMEOUT_MS = 1_000L
        const val MAX_LINE_LENGTH = 64
        const val MAX_UNANSWERED_TRACKED = 3
    }
}
