package app.velvet.core

/**
 * Owns the single Velvet session: its state machine, timers and output loop.
 *
 * Threading: every method must be called on the [Scheduler] thread.
 *
 * Stale-command protection: each session receives a fresh token. Every
 * scheduled callback captures the token it was created for and does nothing
 * if the token is no longer active, and the device adapter independently
 * rejects output for revoked tokens. Stopping revokes the token first, so no
 * asynchronous event can resume or extend a stopped session.
 */
class SessionRuntime(
    private val scheduler: Scheduler,
    private val idGenerator: () -> String,
    private val tickIntervalMs: Long = DEFAULT_TICK_MS,
    /** Runtime evidence for the diagnostics centre; bounded. */
    val diagnostics: DiagnosticsRecorder = DiagnosticsRecorder(scheduler::nowElapsedMs),
    /** Levels from the music being heard, for [PatternSource.MUSIC] sessions. */
    private val music: MusicLevelSource? = null,
) {
    interface Listener {
        fun onSnapshot(snapshot: SessionSnapshot)

        fun onSessionStarted(snapshot: SessionSnapshot)

        fun onSessionFinished(record: SessionRecord, snapshot: SessionSnapshot)

        fun onBreakReminder(count: Int)

        /** Periodic progress for crash recovery. */
        fun onCheckpoint(snapshot: SessionSnapshot)
    }

    var listener: Listener? = null

    private var adapter: DeviceAdapter? = null
    private var phoneBatteryPercent: Int? = null

    private var phase = SessionPhase.IDLE
    private var tokenCounter = 0L
    private var activeToken = NO_TOKEN

    private var sessionId: String? = null
    private var sessionName: String? = null
    private var startElapsedMs = 0L
    private var startWallMs = 0L
    private var endElapsedMs = 0L
    private var spec: PatternSpec? = null
    private var limits: SessionLimits? = null
    private var lastFrame: List<Int>? = null
    private var currentPercent = 0
    private var channelPercents: List<Int> = emptyList()
    private var shaper: TransitionShaper? = null
    private var choreography: ChannelChoreography? = null
    private var lastTickElapsed = 0L
    private var stopReason: StopReason? = null
    private var stopConfirmation: StopConfirmation? = null
    private var breakReminderCount = 0
    private var lastCheckpointElapsed = 0L

    private val recorder = ActivityRecorder()

    /** One recorder per motor, only for devices with more than one. */
    private var channelRecorders: List<ActivityRecorder> = emptyList()
    private var channelLabels: List<String> = emptyList()

    private var tickTask: Cancellable? = null
    private var limitTask: Cancellable? = null
    private var breakTask: Cancellable? = null
    private var stopGuardTask: Cancellable? = null

    /** Stop sent by Pineapples outside a running session; see [SessionSnapshot.standaloneStop]. */
    private var standaloneStop: String? = null
    private var standaloneSeq = 0

    /** Latest algorithm state of channel 0, for diagnostics. */
    var lastPatternState: PatternState? = null
        private set

    val isActive: Boolean get() = phase == SessionPhase.ACTIVE
    val isBusy: Boolean get() = phase == SessionPhase.ACTIVE || phase == SessionPhase.STOPPING

    /** Source of the running (or last) session. */
    val source: PatternSource? get() = spec?.source

    val musicStatus: String? get() = if (spec?.source == PatternSource.MUSIC) music?.status else null
    val musicFramesUsed: Long get() = music?.framesUsed ?: 0
    val musicHitsUsed: Long get() = music?.hitsUsed ?: 0

    fun attachAdapter(newAdapter: DeviceAdapter?) {
        checkThread()
        adapter = newAdapter
        diagnostics.transition(
            if (newAdapter == null) "Device released" else "Device attached: ${newAdapter.descriptor.modelName ?: "not yet identified"}",
        )
    }

    /**
     * Pineapples. Always does something, whatever the phase:
     *  - ACTIVE: ends the session (token revoked first, output dropped, every
     *    motor told to stop).
     *  - STOPPING: the stop already running continues; nothing is restarted.
     *  - otherwise, with an identified device: every motor is told to stop
     *    again, so a device left running after an earlier unconfirmed stop
     *    (or by anything else) is stopped by one press.
     * Never starts or resumes anything.
     */
    fun emergencyStop(inputLatencyMs: Long? = null) {
        checkThread()
        diagnostics.pineapplesPressed("Pineapples pressed (session ${phase.name})", inputLatencyMs)
        when (phase) {
            SessionPhase.ACTIVE -> stop(StopReason.EMERGENCY_STOP)
            SessionPhase.STOPPING -> diagnostics.stopEvent("A stop is already in progress; it continues")
            else -> standaloneDeviceStop()
        }
    }

    private fun standaloneDeviceStop() {
        val device = adapter
        if (device == null || device.linkState != DeviceLinkState.READY || device.capabilities == null) {
            diagnostics.stopEvent("No identified device connected: nothing to send")
            return
        }
        val seq = ++standaloneSeq
        standaloneStop = STANDALONE_PENDING
        diagnostics.stopEvent("Every motor told to stop (no session running)")
        publish()
        device.stop { confirmation ->
            val done = Runnable {
                if (seq != standaloneSeq) return@Runnable
                standaloneStop = confirmation.name
                diagnostics.stopEvent("Stop outside a session: ${confirmation.name}")
                publish()
            }
            if (scheduler.isOnSchedulerThread()) done.run() else scheduler.post(done)
        }
    }

    fun onPhoneBattery(percent: Int) {
        checkThread()
        phoneBatteryPercent = percent
        if (phase == SessionPhase.ACTIVE && SafetyController.isPhoneBatteryTooLow(percent)) {
            stop(StopReason.PHONE_BATTERY_LOW)
        }
    }

    fun onConnectionLost() {
        checkThread()
        if (phase == SessionPhase.ACTIVE) stop(StopReason.CONNECTION_LOST)
    }

    /**
     * A motor did not take or acknowledge a command. The device state is no
     * longer known, so the session ends and every motor is told to stop.
     * It is never resumed automatically.
     */
    fun onOutputFault() {
        checkThread()
        if (phase == SessionPhase.ACTIVE) stop(StopReason.DEVICE_ERROR)
    }

    fun start(request: StartRequest): StartResult {
        checkThread()
        when (phase) {
            SessionPhase.ACTIVE -> return StartResult.Refused(StartRefusal.ALREADY_ACTIVE)
            SessionPhase.STOPPING -> return StartResult.Refused(StartRefusal.STOP_IN_PROGRESS)
            else -> Unit
        }
        val device = adapter
        val ready = device != null && device.linkState == DeviceLinkState.READY && device.capabilities != null
        SafetyController.checkStart(request.limits, phoneBatteryPercent, ready)?.let {
            return StartResult.Refused(it)
        }
        val channels = device!!.capabilities!!.channels
        if (!SafetyController.anyChannelEnabled(request.limits, channels)) {
            return StartResult.Refused(StartRefusal.NO_OUTPUT_ENABLED)
        }
        SafetyController.checkSource(request.spec.source, device.simulated, device.capabilities?.safetyValidated == true)?.let { return StartResult.Refused(it) }
        // A stop still being sent (for example from Pineapples with no session) finishes first.
        if (device.stopInProgress || standaloneStop == STANDALONE_PENDING) {
            return StartResult.Refused(StartRefusal.STOP_IN_PROGRESS)
        }
        val token = ++tokenCounter
        activeToken = token
        device.beginSession(token)

        sessionId = idGenerator()
        sessionName = request.sessionName.take(MAX_NAME_LENGTH)
        startElapsedMs = scheduler.nowElapsedMs()
        startWallMs = scheduler.nowWallMs()
        endElapsedMs = 0L
        spec = request.spec
        limits = request.limits
        lastFrame = null
        currentPercent = 0
        channelPercents = List(channels.size) { 0 }
        shaper = TransitionShaper(channels.size, request.transition)
        choreography = ChannelChoreography.forChannels(channels.size, request.spec.variationSeed)
        lastTickElapsed = 0L
        stopReason = null
        stopConfirmation = null
        breakReminderCount = 0
        lastCheckpointElapsed = 0L
        recorder.reset()
        channelLabels = channels.map { it.label }
        channelRecorders = if (channels.size > 1) {
            if (channelRecorders.size == channels.size) channelRecorders.onEach { it.reset() }
            else List(channels.size) { ActivityRecorder() }
        } else {
            emptyList()
        }
        standaloneStop = null
        standaloneSeq++
        lastPatternState = null
        music?.release()
        phase = SessionPhase.ACTIVE
        diagnostics.transition(
            "IDLE → ACTIVE: ${request.spec.source.name.lowercase()} " +
                "${request.spec.style}/${request.spec.waveform}/${request.spec.flow}/${request.spec.mode}, " +
                "start ${(request.spec.targetLevel * 100).toInt()}% of limit, transition ${request.transition}",
        )

        val id = sessionId!!
        scheduleLimit(token)
        scheduleBreakReminder(token)
        // Announce before the first output, so that even a fault on the very
        // first command is reported after the start, never before it.
        listener?.onSessionStarted(snapshot())
        tick(token)
        if (phase == SessionPhase.ACTIVE) listener?.onSnapshot(snapshot())
        return StartResult.Started(id)
    }

    /** Replace the pattern. Never touches the session clock. */
    fun updateSpec(newSpec: PatternSpec) {
        checkThread()
        if (phase != SessionPhase.ACTIVE) return
        val old = spec
        // The source of a running session never changes: music and pattern sessions are started explicitly.
        spec = newSpec.copy(source = old?.source ?: newSpec.source)
        diagnostics.transition("Pattern changed to ${newSpec.waveform}/${newSpec.flow}, start ${(newSpec.targetLevel * 100).toInt()}%")
        publish()
    }

    /** Apply limit changes mid-session using [SafetyController.mergeMidSession]. */
    fun updateLimits(requested: SessionLimits) {
        checkThread()
        val current = limits ?: return
        if (phase != SessionPhase.ACTIVE) return
        limits = SafetyController.mergeMidSession(current, requested)
        scheduleLimit(activeToken)
        // scheduleLimit stops the session if the shortened limit has already passed.
        if (phase != SessionPhase.ACTIVE) return
        scheduleBreakReminder(activeToken)
        publish()
    }

    /**
     * End the session. Idempotent: only the first call for an active session
     * has any effect, so duplicate or rapid stop requests are harmless.
     */
    fun stop(reason: StopReason) {
        checkThread()
        if (phase != SessionPhase.ACTIVE) return
        activeToken = NO_TOKEN
        cancelTimers()
        phase = SessionPhase.STOPPING
        diagnostics.stopEvent("Session invalidated (${reason.name}): output token revoked, timers cancelled")
        diagnostics.transition("ACTIVE → STOPPING (${reason.name})")
        music?.release()
        stopReason = reason
        endElapsedMs = scheduler.nowElapsedMs()
        currentPercent = 0
        channelPercents = channelPercents.map { 0 }
        // Stops bypass smoothing entirely: the shaper is discarded, not ramped down.
        shaper = null

        val stoppingId = sessionId
        var completed = false
        val complete: (StopConfirmation) -> Unit = complete@{ confirmation ->
            if (completed || phase != SessionPhase.STOPPING || sessionId != stoppingId) return@complete
            completed = true
            finish(confirmation)
        }
        val device = adapter
        if (device == null || device.linkState != DeviceLinkState.READY) {
            diagnostics.stopEvent("No connected device to send the stop to")
            publish()
            complete(StopConfirmation.UNCONFIRMED)
            return
        }
        stopGuardTask = scheduler.postDelayed(STOP_GUARD_MS) {
            diagnostics.stopEvent("Stop not resolved within ${STOP_GUARD_MS} ms: reported as unconfirmed")
            complete(StopConfirmation.UNCONFIRMED)
        }
        diagnostics.stopEvent("Stop commands queued ahead of everything else")
        // The device is told first; telling the UI can wait a few milliseconds.
        device.stop { confirmation ->
            if (scheduler.isOnSchedulerThread()) complete(confirmation) else scheduler.post { complete(confirmation) }
        }
        if (phase == SessionPhase.STOPPING) publish()
    }

    fun snapshot(): SessionSnapshot {
        val currentLimits = limits
        val elapsed = when (phase) {
            SessionPhase.ACTIVE -> scheduler.nowElapsedMs() - startElapsedMs
            SessionPhase.IDLE -> 0L
            else -> endElapsedMs - startElapsedMs
        }
        return SessionSnapshot(
            phase = phase,
            sessionId = sessionId,
            sessionName = sessionName,
            startedAtWallMs = if (sessionId != null) startWallMs else null,
            elapsedMs = elapsed.coerceAtLeast(0),
            effectiveLimitMs = currentLimits?.let { SafetyController.effectiveLimitMs(it) } ?: 0L,
            spec = spec,
            currentPercent = currentPercent,
            capPercent = currentLimits?.let { (it.intensityCap * 100).toInt() } ?: 0,
            stopReason = stopReason,
            stopConfirmation = stopConfirmation,
            breakReminderCount = breakReminderCount,
            channelPercents = channelPercents,
            standaloneStop = standaloneStop,
        )
    }

    private fun tick(token: Long) {
        if (token != activeToken || phase != SessionPhase.ACTIVE) return
        val currentLimits = limits ?: return
        val currentSpec = spec ?: return
        val elapsed = scheduler.nowElapsedMs() - startElapsedMs

        SafetyController.evaluateTick(elapsed, currentLimits, phoneBatteryPercent)?.let {
            stop(it)
            return
        }
        val device = adapter
        val capabilities = device?.capabilities
        if (device == null || capabilities == null || device.linkState != DeviceLinkState.READY) {
            stop(StopReason.CONNECTION_LOST)
            return
        }

        val channels = capabilities.channels
        val currentShaper = shaper
        val currentChoreography = choreography
        if (currentShaper == null || currentChoreography == null || currentShaper.channelCount != channels.size) {
            // The device's channel layout changed under a running session: never guess.
            stop(StopReason.DEVICE_ERROR)
            return
        }

        // 1. Request per channel, as a share (0..1) of that channel's limit:
        //    from the pattern, or from the music being heard.
        // 2. Scaled into each channel's cap, so the shape survives any limit
        //    and the shaper never aims above one. 3. Smoothing. 4. Caps again,
        //    as the final word, so smoothing can never carry output over a limit.
        val caps = SafetyController.channelCaps(currentLimits, channels)
        val shares = when (currentSpec.source) {
            PatternSource.PATTERN -> {
                lastPatternState = PatternEngine.evaluate(currentSpec, elapsed)
                currentChoreography.levelsAt(currentSpec, elapsed)
            }
            PatternSource.MUSIC -> music?.levels(channels.size, elapsed) ?: DoubleArray(channels.size)
        }
        val requested = DoubleArray(channels.size) { i ->
            val share = shares.getOrElse(i) { 0.0 }
            (if (share.isNaN()) 0.0 else share.coerceIn(0.0, 1.0)) * caps[i]
        }
        val shaped = currentShaper.advance(requested, elapsed - lastTickElapsed)
        lastTickElapsed = elapsed
        val frame = SafetyController.clampFrame(shaped, currentLimits, channels)
        currentShaper.limitTo(caps)

        if (frame != lastFrame) {
            device.setOutput(token, frame)
            lastFrame = frame
            // setOutput may report a fault synchronously, which ends the session.
            if (token != activeToken || phase != SessionPhase.ACTIVE) return
        }
        val percents = channels.map { frame[it.index] * 100 / it.maxStep }
        diagnostics.onOutput(OutputSample(elapsed, requested.map { (it * 100).toInt() }, percents))
        // The archive records the strongest channel, the conservative summary.
        val percent = percents.max()
        recorder.record(elapsed, percent)
        for (i in channelRecorders.indices) channelRecorders[i].record(elapsed, percents[i])
        if (percent != currentPercent || percents != channelPercents) {
            currentPercent = percent
            channelPercents = percents
            publish()
        }
        if (elapsed - lastCheckpointElapsed >= CHECKPOINT_INTERVAL_MS) {
            lastCheckpointElapsed = elapsed
            listener?.onCheckpoint(snapshot())
        }
        // Music hits last about 300 ms, so a music session samples faster than patterns.
        val interval = if (currentSpec.source == PatternSource.MUSIC) minOf(tickIntervalMs, MUSIC_TICK_MS) else tickIntervalMs
        tickTask = scheduler.postDelayed(interval) { tick(token) }
    }

    private fun scheduleLimit(token: Long) {
        limitTask?.cancel()
        val currentLimits = limits ?: return
        val remaining = SafetyController.effectiveLimitMs(currentLimits) - (scheduler.nowElapsedMs() - startElapsedMs)
        if (remaining <= 0) {
            stop(SafetyController.limitReason(currentLimits))
            return
        }
        limitTask = scheduler.postDelayed(remaining) {
            if (token == activeToken && phase == SessionPhase.ACTIVE) {
                // Re-check with the monotonic clock; postDelayed only guarantees "not earlier".
                val elapsed = scheduler.nowElapsedMs() - startElapsedMs
                val latest = limits ?: return@postDelayed
                if (elapsed >= SafetyController.effectiveLimitMs(latest)) {
                    stop(SafetyController.limitReason(latest))
                } else {
                    scheduleLimit(token)
                }
            }
        }
    }

    private fun scheduleBreakReminder(token: Long) {
        breakTask?.cancel()
        breakTask = null
        val interval = limits?.breakReminderIntervalMs ?: return
        val elapsed = scheduler.nowElapsedMs() - startElapsedMs
        val next = interval - (elapsed % interval)
        breakTask = scheduler.postDelayed(next) {
            if (token == activeToken && phase == SessionPhase.ACTIVE) {
                breakReminderCount++
                listener?.onBreakReminder(breakReminderCount)
                publish()
                scheduleBreakReminder(token)
            }
        }
    }

    private fun finish(confirmation: StopConfirmation) {
        stopGuardTask?.cancel()
        stopGuardTask = null
        stopConfirmation = confirmation
        phase = if (confirmation == StopConfirmation.UNCONFIRMED) SessionPhase.STOP_UNCONFIRMED else SessionPhase.STOPPED
        diagnostics.stopEvent("Stop result: ${confirmation.name}")
        diagnostics.transition("STOPPING → ${phase.name}")
        val (samples, interval) = recorder.downsample(MAX_GRAPH_POINTS)
        val record = SessionRecord(
            sessionId = sessionId!!,
            sessionName = sessionName.orEmpty(),
            startedAtWallMs = startWallMs,
            durationMs = (endElapsedMs - startElapsedMs).coerceAtLeast(0),
            durationApproximate = false,
            stopReason = stopReason!!,
            stopConfirmation = confirmation,
            spec = spec,
            deviceModel = adapter?.descriptor?.modelName,
            peakPercent = recorder.peakPercent,
            averagePercent = recorder.averagePercent(),
            samples = samples,
            sampleIntervalMs = interval,
            channels = channelRecorders.mapIndexed { i, r ->
                ChannelRecord(
                    label = channelLabels[i],
                    peakPercent = r.peakPercent,
                    averagePercent = r.averagePercent(),
                    // Same buckets and point count as [samples]: every recorder saw every tick.
                    samples = r.downsample(MAX_GRAPH_POINTS).first,
                )
            },
        )
        val snapshot = snapshot()
        listener?.onSessionFinished(record, snapshot)
        listener?.onSnapshot(snapshot)
    }

    private fun publish() {
        listener?.onSnapshot(snapshot())
    }

    private fun cancelTimers() {
        tickTask?.cancel()
        limitTask?.cancel()
        breakTask?.cancel()
        tickTask = null
        limitTask = null
        breakTask = null
    }

    private fun checkThread() {
        check(scheduler.isOnSchedulerThread()) { "SessionRuntime used off the scheduler thread" }
    }

    companion object {
        const val NO_TOKEN = 0L
        const val STANDALONE_PENDING = "PENDING"
        const val DEFAULT_TICK_MS = 250L
        const val MUSIC_TICK_MS = 100L
        const val STOP_GUARD_MS = 4_000L
        const val CHECKPOINT_INTERVAL_MS = 30_000L
        const val MAX_GRAPH_POINTS = 240
        const val MAX_NAME_LENGTH = 64
    }
}
