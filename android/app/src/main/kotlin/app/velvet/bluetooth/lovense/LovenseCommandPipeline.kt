package app.velvet.bluetooth.lovense

import app.velvet.core.Cancellable
import app.velvet.core.CommandEvent
import app.velvet.core.CommandKind
import app.velvet.core.CommandStage
import app.velvet.core.LinkDiagnostics
import app.velvet.core.Scheduler
import app.velvet.core.StopConfirmation

/** Byte transport for the pipeline: a GATT characteristic in production, a fake in tests. */
fun interface LovenseTransport {
    /** Begin writing [bytes]. Returns false if the write could not be started. */
    fun write(bytes: ByteArray): Boolean
}

enum class LovenseQuery { DEVICE_TYPE, BATTERY }

/**
 * How motor and stop commands are confirmed on one connection.
 *
 * [REPLY]: the device answers each with "OK;" (the documented behaviour), and
 * a missing "OK;" is a fault.
 *
 * [WRITE_ONLY]: learned from evidence only. A motor command went unanswered,
 * no motor or stop command had ever been answered on this connection, yet the
 * device still answered "DeviceType;" with its own model. The device is
 * responsive but does not acknowledge motor commands, as Buttplug.io assumes
 * for every Lovense device (it never waits for "OK;"). Commands then count as
 * sent once Android confirms the write, never as acknowledged; the device is
 * checked on every [LovenseCommandPipeline.HEARTBEAT_INTERVAL_MS] with
 * "DeviceType;" (as Buttplug.io's Lovense keepalive does), and missing
 * [LovenseCommandPipeline.MAX_HEARTBEAT_MISSES] answers in a row ends the
 * session.
 */
enum class AckMode { REPLY, WRITE_ONLY }

/**
 * The one place where Velvet schedules Lovense commands, correlates replies
 * and recovers from errors. Android allows one outstanding GATT operation, and
 * Lovense answers every command with an unlabelled "OK;", so commands are
 * strictly serialised and each reply belongs to the write before it.
 *
 * Output is a frame: one step per channel (see [OutputScheme]). The pipeline
 * keeps what each channel was last confirmed at, and writes only channels
 * whose wanted value differs, so unchanged motors cost no traffic.
 *
 * Guarantees:
 *  - Stop has absolute priority. It cancels queued output and queries,
 *    preempts an in-flight command as soon as the radio allows, and retries
 *    each part. Stops are never smoothed or delayed.
 *  - A stop is reported ACKNOWLEDGED only if every part was acknowledged;
 *    COMMAND_SENT if every part was written but not all acknowledged;
 *    otherwise UNCONFIRMED. Never more than the evidence supports.
 *  - Output is coalesced: only the newest frame is pursued.
 *  - During a session, any output write that cannot be started, fails, or is
 *    not acknowledged in time is an output fault: output is refused from then
 *    on and [onOutputFault] is called once, so the session ends and stops
 *    every motor. Nothing is retried silently. The one exception is learned
 *    from evidence and never weakens a device that does acknowledge: see
 *    [AckMode.WRITE_ONLY], in which a device that stops answering check-ins
 *    is an output fault instead.
 *  - Output is gated by a session token; stop revokes it, so a stale frame can
 *    never be written after a stop.
 *  - Queues are bounded and every operation completes within a bounded time.
 *
 * Must be used on the [Scheduler] thread.
 */
class LovenseCommandPipeline(
    private val scheduler: Scheduler,
    private val transport: LovenseTransport,
    private val onUnsolicitedBattery: (Int) -> Unit,
    private val onOutputFault: (String) -> Unit = {},
    /** Plain-text protocol events for the local connection report. Never user data. */
    private val trace: (String) -> Unit = {},
    /** Told once if this connection switches to [AckMode.WRITE_ONLY]. */
    private val onAckModeChanged: (AckMode) -> Unit = {},
    /** Every command's progress (sent, written, acknowledged...), for the diagnostics centre. */
    private val onCommand: (CommandEvent) -> Unit = {},
) {
    /** True while a stop sequence is running; new sessions must wait for it. */
    val stopInProgress: Boolean get() = stopRequested

    private fun observe(stage: CommandStage, command: InFlight) {
        val kind = when (command.kind) {
            Kind.LEVEL -> CommandKind.OUTPUT
            Kind.STOP -> CommandKind.STOP
            Kind.QUERY -> CommandKind.QUERY
        }
        val text = command.write?.text ?: when (command.query) {
            LovenseQuery.DEVICE_TYPE -> "DeviceType;"
            LovenseQuery.BATTERY -> "Battery;"
            null -> ""
        }
        onCommand(CommandEvent(scheduler.nowElapsedMs(), stage, kind, text))
    }

    private enum class Kind { LEVEL, QUERY, STOP }

    private class InFlight(
        val kind: Kind,
        val query: LovenseQuery? = null,
        val write: LovenseProtocol.PlannedWrite? = null,
        val part: Int = 0,
        var writeDone: Boolean = false,
        var timeout: Cancellable? = null,
        var startedAtMs: Long = 0,
        /**
         * A matching reply that arrived before Android reported the write as
         * complete. A device may answer before the write callback is
         * delivered; the reply is kept and used once the write is confirmed,
         * so the next write still waits for the radio.
         */
        var earlyReply: String? = null,
        /** For stop parts: which pass of the stop sequence this write belongs to. */
        val stopPhase: StopPhase? = null,
    )

    private class PendingQuery(val query: LovenseQuery, val callback: (String?) -> Unit)

    /**
     * Command scheme of the identified model. Set once after identification;
     * before that, only identification and battery queries are ever sent.
     */
    var outputScheme: OutputScheme? = null
        set(value) {
            field = value
            confirmed = IntArray(value?.let(LovenseProtocol::channelCount) ?: 0) { UNKNOWN }
        }

    /** Channels the identified model has, or 0 before identification. */
    val channelCount: Int get() = confirmed.size

    /**
     * Model code the device identified as ("P" for Edge). Liveness checks in
     * [AckMode.WRITE_ONLY] must be answered with this same code.
     */
    var expectedDeviceType: String? = null

    /** How motor commands are confirmed on this connection. See [AckMode]. */
    var ackMode: AckMode = AckMode.REPLY
        private set

    /** Motor and stop commands answered with "OK;" on this connection. */
    private var motorAcks = 0L
    private var deliveredWithoutReply = 0L
    private var probing = false
    private var lateOkDuringProbe = false
    private var heartbeat: Cancellable? = null
    private var heartbeatMisses = 0
    private var heartbeatFailures = 0L

    private var acceptedToken = NO_TOKEN
    private var wanted: IntArray? = null
    private var confirmed = IntArray(0)
    private var faulted = false
    private var lastWasLevel = false

    private val queries = ArrayDeque<PendingQuery>()
    private var activeQuery: PendingQuery? = null
    private var inFlight: InFlight? = null
    private val stopCallbacks = mutableListOf<(StopConfirmation) -> Unit>()
    private var stopRequested = false
    private var stopWrites: List<LovenseProtocol.PlannedWrite> = emptyList()
    private var stopPart = 0
    private var stopPartAttempts = 0
    private var stopWritten = BooleanArray(0)
    private var stopAcked = BooleanArray(0)
    private var stopPhase = StopPhase.DELIVER

    /** Stop parts written in the deliver pass; their "OK"s cannot be told apart. */
    private var deliveredStops = 0

    /** "OK" lines received during the deliver pass and the settle pause. */
    private var settleOks = 0
    private var stopTimer: Cancellable? = null

    /** Started stop sequences on this connection, for diagnostics. */
    var stopSequences: Int = 0
        private set

    /**
     * A stop sequence has two passes. DELIVER writes every motor's stop back
     * to back, waiting only for the radio, so no motor waits for another
     * motor's reply. SETTLE gives the device a moment to answer them. CONFIRM
     * writes every stop again, one at a time, and only there is an "OK" taken
     * as a particular motor's acknowledgement (replies are unlabelled).
     */
    private enum class StopPhase { DELIVER, SETTLE, CONFIRM }
    private val rxBuffer = StringBuilder()
    private var rxFlush: Cancellable? = null
    private var discardingLine = false
    private var closed = false

    /** "OK" replies still owed by commands we stopped waiting for. */
    private var unansweredOk = 0

    /** Count of output requests rejected (stale token, wrong size, after a fault). Exposed for tests. */
    var rejectedStaleCommands: Int = 0
        private set

    private var lastAckLatency: Long? = null
    private var averageAckLatency: Double? = null
    private var maxAckLatency: Long? = null
    private var acknowledged = 0L
    private var ackFailures = 0L
    private var writeFailures = 0L
    private var supersededFrames = 0L

    /** Link health counters for diagnostics. Firmware is filled in by the adapter. */
    fun diagnostics(firmware: Int?): LinkDiagnostics = LinkDiagnostics(
        firmware = firmware,
        lastAckLatencyMs = lastAckLatency,
        averageAckLatencyMs = averageAckLatency?.toLong(),
        maxAckLatencyMs = maxAckLatency,
        acknowledgedCommands = acknowledged,
        acknowledgementFailures = ackFailures,
        writeFailures = writeFailures,
        supersededFrames = supersededFrames,
        queueDepth = queries.size + (if (wanted != null) 1 else 0) + (if (inFlight != null) 1 else 0) +
            (if (stopRequested) (stopWrites.size - stopPart).coerceAtLeast(0) else 0),
        outputFaulted = faulted,
        acknowledgementMode = when (ackMode) {
            AckMode.REPLY -> LinkDiagnostics.ACK_REPLY
            AckMode.WRITE_ONLY -> LinkDiagnostics.ACK_WRITE_ONLY
        },
        sentWithoutAcknowledgement = deliveredWithoutReply,
        missedCheckIns = heartbeatFailures,
    )

    private fun noteAck(current: InFlight) {
        val latency = scheduler.nowElapsedMs() - current.startedAtMs
        acknowledged++
        lastAckLatency = latency
        averageAckLatency = averageAckLatency?.let { it * 0.8 + latency * 0.2 } ?: latency.toDouble()
        if (latency > (maxAckLatency ?: -1)) maxAckLatency = latency
    }

    /** Writes sent for output frames, for traffic tests. */
    var levelWrites: Int = 0
        private set

    /** The value every channel was last confirmed at, or null if unknown or mixed. */
    val lastSentLevel: Int?
        get() = confirmed.firstOrNull()?.takeIf { v -> v != UNKNOWN && confirmed.all { it == v } }

    /** Last confirmed value per channel (-1 = unknown). */
    fun confirmedFrame(): IntArray = confirmed.copyOf()

    fun beginSession(token: Long) {
        require(token != NO_TOKEN)
        acceptedToken = token
        unansweredOk = 0
        faulted = false
        heartbeatMisses = 0
        // The device may have been changed since we last knew; send the first frame in full.
        confirmed.fill(UNKNOWN)
        scheduleHeartbeat()
    }

    /** Request one step per channel. */
    fun setOutput(token: Long, steps: List<Int>) {
        val scheme = outputScheme
        if (closed || stopRequested || faulted || token == NO_TOKEN || token != acceptedToken ||
            scheme == null || steps.size != channelCount
        ) {
            rejectedStaleCommands++
            return
        }
        // An unfinished older frame is obsolete: it is dropped, never sent late.
        if (wanted != null) supersededFrames++
        wanted = IntArray(steps.size) { steps[it].coerceIn(0, LovenseProtocol.MAX_VIBRATE_STEP) }
        pump()
    }

    /** Every channel at the same [step]. */
    fun setLevel(token: Long, step: Int) = setOutput(token, List(channelCount.coerceAtLeast(1)) { step })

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
        wanted = null
        cancelHeartbeat()
        val scheme = outputScheme
        if (closed || scheme == null) {
            // Never send speculative commands to an unidentified device.
            onComplete(StopConfirmation.UNCONFIRMED)
            return
        }
        stopCallbacks += onComplete
        // Already stopping: this request joins the sequence in progress.
        if (stopRequested) return
        stopRequested = true
        stopSequences++
        stopWrites = LovenseProtocol.stopWrites(scheme)
        stopPart = 0
        stopPartAttempts = 0
        stopWritten = BooleanArray(stopWrites.size)
        stopAcked = BooleanArray(stopWrites.size)
        stopPhase = StopPhase.DELIVER
        deliveredStops = 0
        settleOks = 0
        stopTimer?.cancel()
        stopTimer = null
        trace("Stop sequence $stopSequences: every motor told to stop, then confirmed one by one")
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
            writeFailures++
            trace(
                "${current.label()}: write not confirmed by Android" +
                    (if (current.earlyReply != null) " (a reply had already arrived; not used)" else ""),
            )
            observe(CommandStage.FAILED, current)
            when (current.kind) {
                Kind.STOP -> retryOrAdvanceStop()
                Kind.QUERY -> completeActiveQuery(null)
                Kind.LEVEL -> fault(FAULT_WRITE_FAILED, current)
            }
            pump()
            return
        }
        observe(CommandStage.WRITTEN, current)
        if (current.kind == Kind.STOP) {
            stopWritten[current.part] = true
            if (current.stopPhase == StopPhase.DELIVER) {
                // Deliver pass: on to the next motor at once; replies are counted, not attributed.
                inFlight = null
                deliveredStops++
                if (current.earlyReply != null) settleOks++
                advanceStop()
                return
            }
        }
        val early = current.earlyReply
        if (early != null) {
            accept(current, early)
            return
        }
        if (ackMode == AckMode.WRITE_ONLY && current.kind != Kind.QUERY) {
            completeWithoutReply(current)
            return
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
        if (closed) return
        rxFlush?.cancel()
        rxFlush = null
        for (b in bytes) {
            val c = (b.toInt() and 0xFF).toChar()
            // Padding and line breaks are never part of a reply.
            if (c == '\u0000' || c == '\r' || c == '\n') continue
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
        if (rxBuffer.isNotEmpty() && !discardingLine) {
            // A reply without its ';' terminator: take it as complete once the
            // device has been quiet for a moment, rather than dropping it.
            rxFlush = scheduler.postDelayed(RX_IDLE_FLUSH_MS) {
                rxFlush = null
                if (closed || rxBuffer.isEmpty()) return@postDelayed
                val line = rxBuffer.toString()
                rxBuffer.setLength(0)
                trace("Reply had no ';' terminator; taken as complete after $RX_IDLE_FLUSH_MS ms of silence")
                onLine(line)
            }
        }
    }

    /** Link lost or closed: complete everything with failure. */
    fun close() {
        if (closed) return
        closed = true
        cancelHeartbeat()
        rxFlush?.cancel()
        rxFlush = null
        stopTimer?.cancel()
        stopTimer = null
        acceptedToken = NO_TOKEN
        wanted = null
        inFlight?.timeout?.cancel()
        inFlight = null
        failQueries()
        completeActiveQuery(null)
        if (stopRequested) finishStop(stopResult())
    }

    private fun onLine(line: String) {
        val current = inFlight
        if (ackMode == AckMode.WRITE_ONLY && LovenseProtocol.isOk(line) && acceptedToken != NO_TOKEN && !faulted) {
            // Write-only was learned because no "OK" came; one arriving now means
            // the device does acknowledge, just too slowly. That has always been
            // a fault, and the learned exception must not hide it.
            trace("An \"OK\" arrived on a connection learned as not acknowledging: the device acknowledges too slowly")
            // The device does reply: wait for "OK" again from now on, and never relearn.
            ackMode = AckMode.REPLY
            motorAcks++
            cancelHeartbeat()
            onAckModeChanged(AckMode.REPLY)
            fault(FAULT_UNACKNOWLEDGED, channels = null)
            return
        }
        if (stopRequested && stopPhase != StopPhase.CONFIRM && LovenseProtocol.isOk(line)) {
            // An answer to the deliver pass, or one still owed by a command
            // abandoned for the stop. Neither is taken as a particular motor's
            // acknowledgement. Owed answers are paid off first, so they can't
            // later be mistaken for a confirm-pass acknowledgement.
            if (unansweredOk > 0) {
                unansweredOk--
                return
            }
            settleOks++
            if (stopPhase == StopPhase.SETTLE && settleOks >= deliveredStops) {
                stopTimer?.cancel()
                stopTimer = null
                beginConfirm()
            }
            return
        }
        if (LovenseProtocol.isOk(line) && unansweredOk > 0 && current?.kind != Kind.LEVEL) {
            // A late reply to an earlier command. Never let it count as a stop
            // acknowledgement: being conservative here only ever under-reports.
            unansweredOk--
            if (probing) lateOkDuringProbe = true
            trace("Late \"OK\" from an earlier command ignored")
            return
        }
        if (current != null && matches(current, line)) {
            if (current.writeDone) {
                accept(current, line)
            } else if (current.earlyReply == null) {
                current.earlyReply = line
                trace("${current.label()}: reply arrived before Android confirmed the write; kept until it does")
            }
            return
        }
        val battery = LovenseProtocol.parseBattery(line)
        if (battery != null) {
            onUnsolicitedBattery(battery)
        } else {
            trace("Reply not recognised while ${current?.label() ?: "idle"}")
        }
    }

    /** [line] answers [current], whose write Android has confirmed. */
    private fun accept(current: InFlight, line: String) {
        current.timeout?.cancel()
        inFlight = null
        noteAck(current)
        observe(CommandStage.ACKNOWLEDGED, current)
        if (current.kind != Kind.QUERY) motorAcks++
        when (current.kind) {
            Kind.STOP -> {
                stopAcked[current.part] = true
                stopWrites[current.part].channels.forEach { confirmed[it] = 0 }
                advanceStop()
            }
            Kind.QUERY -> completeActiveQuery(line)
            Kind.LEVEL -> {
                val w = current.write!!
                w.channels.forEachIndexed { i, ch -> confirmed[ch] = w.values[i] }
            }
        }
        pump()
    }

    private fun InFlight.label(): String = when (kind) {
        Kind.QUERY -> if (query == LovenseQuery.DEVICE_TYPE) "Identification request" else "Battery request"
        Kind.LEVEL -> "Motor command"
        Kind.STOP -> "Stop command"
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
        trace("${current.label()}: no reply within ${replyTimeoutFor(current.kind)} ms")
        observe(if (current.writeDone) CommandStage.NO_REPLY else CommandStage.FAILED, current)
        if (current.writeDone && current.kind != Kind.QUERY) ackFailures++
        when (current.kind) {
            Kind.STOP -> {
                if (current.writeDone) noteUnansweredOk()
                retryOrAdvanceStop()
            }
            Kind.QUERY -> completeActiveQuery(null)
            Kind.LEVEL -> {
                if (current.writeDone) noteUnansweredOk()
                when {
                    !current.writeDone -> fault(FAULT_WRITE_FAILED, current)
                    canLearnWriteOnly() -> startProbe(current)
                    else -> fault(FAULT_UNACKNOWLEDGED, current)
                }
            }
        }
        pump()
    }

    /**
     * A write the device is not expected to answer ([AckMode.WRITE_ONLY]) was
     * confirmed by Android: it counts as sent, never as acknowledged. Every
     * stop part is still written twice (deliver and confirm passes), spaced
     * apart, as a missing "OK;" can't prompt a retry.
     */
    private fun completeWithoutReply(current: InFlight) {
        current.timeout?.cancel()
        inFlight = null
        deliveredWithoutReply++
        val w = current.write!!
        w.channels.forEachIndexed { i, ch -> confirmed[ch] = w.values[i] }
        if (current.kind == Kind.STOP) {
            stopTimer = scheduler.postDelayed(STOP_REPEAT_SPACING_MS) {
                stopTimer = null
                advanceStop()
            }
        } else {
            pump()
        }
    }

    /**
     * Whether a missing "OK;" may be investigated instead of ending the
     * session at once: only while the connection's behaviour is still
     * unknown, i.e. the device has never acknowledged a motor or stop
     * command. A device that has acknowledged and then falls silent is
     * always a fault.
     */
    private fun canLearnWriteOnly(): Boolean =
        ackMode == AckMode.REPLY && motorAcks == 0L && !probing && !faulted && acceptedToken != NO_TOKEN

    /**
     * Holds output and asks the device "DeviceType;". See [AckMode.WRITE_ONLY].
     * Bounded: the check is a normal query with its own timeout.
     */
    private fun startProbe(current: InFlight) {
        probing = true
        lateOkDuringProbe = false
        // The unanswered value may or may not have been applied.
        current.write?.channels?.forEach { confirmed[it] = UNKNOWN }
        trace(
            "${current.label()} \"${current.write?.text}\" got no \"OK\" within $LEVEL_REPLY_TIMEOUT_MS ms, " +
                "and no motor command has been acknowledged on this connection. Output held; " +
                "checking whether the device still answers (\"DeviceType;\")",
        )
        val token = acceptedToken
        queries.addFirst(PendingQuery(LovenseQuery.DEVICE_TYPE) { reply -> onProbeResult(token, current, reply) })
    }

    private fun onProbeResult(token: Long, unanswered: InFlight, reply: String?) {
        probing = false
        if (closed || stopRequested || token != acceptedToken) return
        val type = reply?.let(LovenseProtocol::parseDeviceType)
        val expected = expectedDeviceType
        when {
            lateOkDuringProbe -> {
                trace("The \"OK\" arrived after the ${LEVEL_REPLY_TIMEOUT_MS} ms limit: the device does acknowledge, too slowly")
                fault(FAULT_UNACKNOWLEDGED, unanswered)
            }
            type == null -> {
                trace("The device did not answer the check either")
                fault(FAULT_UNACKNOWLEDGED, unanswered)
            }
            expected != null && type.identifier != expected -> {
                trace("The check was answered with model \"${type.identifier}\", expected \"$expected\"")
                fault(FAULT_UNACKNOWLEDGED, unanswered)
            }
            else -> {
                ackMode = AckMode.WRITE_ONLY
                trace(
                    "The device answered the check (\"${type.identifier}\") but does not acknowledge motor commands. " +
                        "From now on on this connection: motor and stop commands count as sent (never as acknowledged) " +
                        "once Android confirms the write, stops are written twice, and the device must answer a " +
                        "check-in every $HEARTBEAT_INTERVAL_MS ms or the session ends",
                )
                onAckModeChanged(AckMode.WRITE_ONLY)
                scheduleHeartbeat()
            }
        }
        pump()
    }

    private fun scheduleHeartbeat() {
        cancelHeartbeat()
        if (ackMode != AckMode.WRITE_ONLY || closed || faulted || acceptedToken == NO_TOKEN) return
        val token = acceptedToken
        heartbeat = scheduler.postDelayed(HEARTBEAT_INTERVAL_MS) { checkIn(token) }
    }

    private fun cancelHeartbeat() {
        heartbeat?.cancel()
        heartbeat = null
    }

    /** One liveness check in [AckMode.WRITE_ONLY]; repeated at once after a miss. */
    private fun checkIn(token: Long) {
        heartbeat = null
        if (closed || stopRequested || faulted || token != acceptedToken) return
        if (queries.size >= MAX_QUEUED_QUERIES) {
            scheduleHeartbeat()
            return
        }
        queries.addLast(
            PendingQuery(LovenseQuery.DEVICE_TYPE) { reply ->
                if (closed || stopRequested || token != acceptedToken) return@PendingQuery
                val type = reply?.let(LovenseProtocol::parseDeviceType)
                val expected = expectedDeviceType
                if (type != null && (expected == null || type.identifier == expected)) {
                    heartbeatMisses = 0
                    scheduleHeartbeat()
                } else {
                    heartbeatMisses++
                    heartbeatFailures++
                    trace("Check-in not answered ($heartbeatMisses of $MAX_HEARTBEAT_MISSES)")
                    if (heartbeatMisses >= MAX_HEARTBEAT_MISSES) {
                        trace("The device stopped answering check-ins; ending the session")
                        fault(FAULT_UNRESPONSIVE, channels = null)
                    } else {
                        checkIn(token)
                    }
                }
            },
        )
        pump()
    }

    private fun fault(code: String, current: InFlight) = fault(code, current.write?.channels)

    /**
     * An output write was not delivered or not acknowledged, or the device
     * stopped answering. The channels concerned are now unknown, output is
     * refused until the next session, and the owner is told once so it can
     * end the session and stop every motor.
     */
    private fun fault(code: String, channels: IntArray?) {
        (channels ?: confirmed.indices.toList().toIntArray()).forEach { confirmed[it] = UNKNOWN }
        wanted = null
        if (faulted || acceptedToken == NO_TOKEN) return
        faulted = true
        acceptedToken = NO_TOKEN
        cancelHeartbeat()
        onOutputFault(code)
    }

    private fun noteUnansweredOk() {
        if (unansweredOk < MAX_UNANSWERED_TRACKED) unansweredOk++
    }

    private fun pump() {
        if (closed || inFlight != null) return
        if (stopRequested) {
            // Waiting out a retry back-off, the settle pause or write-only spacing.
            if (stopTimer != null || stopPhase == StopPhase.SETTLE) return
            if (stopCallbacks.isNotEmpty() && stopPart < stopWrites.size) {
                val part = stopWrites[stopPart]
                send(InFlight(Kind.STOP, write = part, part = stopPart, stopPhase = stopPhase), part.bytes)
            }
            return
        }
        // Let a waiting query through between output writes, so a busy pattern
        // can never starve battery reads. While checking an unanswered motor
        // command, output is held entirely.
        if (!probing && !(lastWasLevel && queries.isNotEmpty())) {
            val scheme = outputScheme
            val want = wanted
            if (want != null && scheme != null) {
                val next = LovenseProtocol.nextWrite(scheme, want, confirmed)
                if (next == null) {
                    wanted = null
                } else {
                    lastWasLevel = true
                    levelWrites++
                    send(InFlight(Kind.LEVEL, write = next), next.bytes)
                    return
                }
            }
        }
        lastWasLevel = false
        val next = queries.removeFirstOrNull() ?: return
        activeQuery = next
        val bytes = when (next.query) {
            LovenseQuery.DEVICE_TYPE -> LovenseProtocol.DEVICE_TYPE_QUERY
            LovenseQuery.BATTERY -> LovenseProtocol.BATTERY_QUERY
        }
        send(InFlight(Kind.QUERY, query = next.query), bytes)
    }

    private fun send(command: InFlight, bytes: ByteArray) {
        if (command.kind == Kind.STOP) stopPartAttempts++
        command.startedAtMs = scheduler.nowElapsedMs()
        inFlight = command
        observe(CommandStage.SENT, command)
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

    /**
     * The current stop part failed or went unanswered: retry it after a short,
     * growing back-off (a radio that is momentarily busy gets time to clear),
     * or move on to the next motor.
     */
    private fun retryOrAdvanceStop() {
        val limit = if (stopPhase == StopPhase.DELIVER) MAX_STOP_DELIVER_ATTEMPTS else MAX_STOP_ATTEMPTS
        if (stopPartAttempts < limit) {
            stopTimer = scheduler.postDelayed(STOP_RETRY_BACKOFF_MS * stopPartAttempts) {
                stopTimer = null
                pump()
            }
        } else {
            advanceStop()
        }
    }

    private fun advanceStop() {
        if (!stopRequested) return
        stopPart++
        stopPartAttempts = 0
        if (stopPart < stopWrites.size) {
            pump()
            return
        }
        when (stopPhase) {
            StopPhase.DELIVER -> beginSettle()
            StopPhase.CONFIRM -> finishStop(stopResult())
            StopPhase.SETTLE -> Unit
        }
    }

    /** Every motor has been told to stop once. Give the device a moment to answer. */
    private fun beginSettle() {
        stopPhase = StopPhase.SETTLE
        if (ackMode == AckMode.REPLY && deliveredStops > 0 && settleOks >= deliveredStops) {
            beginConfirm()
            return
        }
        val wait = if (ackMode == AckMode.WRITE_ONLY || deliveredStops == 0) STOP_REPEAT_SPACING_MS else STOP_SETTLE_MS
        stopTimer = scheduler.postDelayed(wait) {
            stopTimer = null
            beginConfirm()
        }
    }

    private fun beginConfirm() {
        if (!stopRequested || stopPhase != StopPhase.SETTLE) return
        if (ackMode == AckMode.REPLY) {
            // Deliver-pass answers still owed must never count as a confirm-pass acknowledgement.
            repeat((deliveredStops - settleOks).coerceAtLeast(0)) { noteUnansweredOk() }
        }
        trace("Stop sequence $stopSequences: $deliveredStops of ${stopWrites.size} stop commands delivered; confirming")
        stopPhase = StopPhase.CONFIRM
        stopPart = 0
        stopPartAttempts = 0
        pump()
    }

    private fun stopResult(): StopConfirmation = when {
        stopAcked.isNotEmpty() && stopAcked.all { it } -> StopConfirmation.ACKNOWLEDGED
        stopWritten.isNotEmpty() && stopWritten.all { it } -> StopConfirmation.COMMAND_SENT
        else -> StopConfirmation.UNCONFIRMED
    }

    private fun finishStop(result: StopConfirmation) {
        if (!stopRequested) return
        stopRequested = false
        stopTimer?.cancel()
        stopTimer = null
        trace("Stop sequence $stopSequences finished: ${result.name}")
        val callbacks = stopCallbacks.toList()
        stopCallbacks.clear()
        callbacks.forEach { it(result) }
    }

    private fun abandonInFlight() {
        val current = inFlight ?: return
        current.timeout?.cancel()
        inFlight = null
        observe(CommandStage.DROPPED, current)
        when (current.kind) {
            Kind.QUERY -> completeActiveQuery(null)
            Kind.LEVEL -> {
                // Its value may or may not have been applied.
                current.write?.channels?.forEach { confirmed[it] = UNKNOWN }
                if (current.writeDone) noteUnansweredOk()
            }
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
        const val UNKNOWN = -1
        const val MAX_QUEUED_QUERIES = 4

        /** Attempts per stop part (each motor's stop is retried independently). */
        const val MAX_STOP_ATTEMPTS = 2

        /** Attempts per motor in the deliver pass, where a write the radio refuses is retried. */
        const val MAX_STOP_DELIVER_ATTEMPTS = 3

        /** Back-off per failed stop attempt: 50 ms, then 100 ms. */
        const val STOP_RETRY_BACKOFF_MS = 50L

        /** Longest wait for the deliver pass to be answered before confirming. */
        const val STOP_SETTLE_MS = 300L

        /** Gap between repeated stop writes to a device that does not answer them. */
        const val STOP_REPEAT_SPACING_MS = 60L
        const val WRITE_TIMEOUT_MS = 1_000L

        /**
         * An output write not acknowledged within this time is a fault that ends
         * the session. Generous, so ordinary radio delays don't end sessions;
         * Pineapples never waits for it (stop preempts).
         */
        const val LEVEL_REPLY_TIMEOUT_MS = 1_000L
        const val QUERY_REPLY_TIMEOUT_MS = 500L
        const val STOP_REPLY_TIMEOUT_MS = 700L
        const val MAX_LINE_LENGTH = 64

        /** Quiet time after which an unterminated reply is taken as complete. */
        const val RX_IDLE_FLUSH_MS = 150L
        const val MAX_UNANSWERED_TRACKED = 3

        /**
         * In [AckMode.WRITE_ONLY], how often the device must answer
         * "DeviceType;" during a session. With [QUERY_REPLY_TIMEOUT_MS] and
         * [MAX_HEARTBEAT_MISSES], an unresponsive device ends the session
         * within about 2 seconds.
         */
        const val HEARTBEAT_INTERVAL_MS = 1_000L
        const val MAX_HEARTBEAT_MISSES = 2

        const val FAULT_UNACKNOWLEDGED = "COMMAND_UNACKNOWLEDGED"
        const val FAULT_WRITE_FAILED = "COMMAND_WRITE_FAILED"
        const val FAULT_UNRESPONSIVE = "DEVICE_UNRESPONSIVE"
    }
}
