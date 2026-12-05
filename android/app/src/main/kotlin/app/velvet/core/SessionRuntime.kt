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
    private var lastStep = -1
    private var currentPercent = 0
    private var stopReason: StopReason? = null
    private var stopConfirmation: StopConfirmation? = null
    private var breakReminderCount = 0
    private var lastCheckpointElapsed = 0L

    private val recorder = ActivityRecorder()

    private var tickTask: Cancellable? = null
    private var limitTask: Cancellable? = null
    private var breakTask: Cancellable? = null
    private var stopGuardTask: Cancellable? = null

    val isActive: Boolean get() = phase == SessionPhase.ACTIVE
    val isBusy: Boolean get() = phase == SessionPhase.ACTIVE || phase == SessionPhase.STOPPING

    fun attachAdapter(newAdapter: DeviceAdapter?) {
        checkThread()
        adapter = newAdapter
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
        val token = ++tokenCounter
        activeToken = token
        device!!.beginSession(token)

        sessionId = idGenerator()
        sessionName = request.sessionName.take(MAX_NAME_LENGTH)
        startElapsedMs = scheduler.nowElapsedMs()
        startWallMs = scheduler.nowWallMs()
        endElapsedMs = 0L
        spec = request.spec
        limits = request.limits
        lastStep = -1
        currentPercent = 0
        stopReason = null
        stopConfirmation = null
        breakReminderCount = 0
        lastCheckpointElapsed = 0L
        recorder.reset()
        phase = SessionPhase.ACTIVE

        scheduleLimit(token)
        scheduleBreakReminder(token)
        tick(token)
        val snapshot = snapshot()
        listener?.onSessionStarted(snapshot)
        listener?.onSnapshot(snapshot)
        return StartResult.Started(sessionId!!)
    }

    /** Replace the pattern. Never touches the session clock. */
    fun updateSpec(newSpec: PatternSpec) {
        checkThread()
        if (phase != SessionPhase.ACTIVE) return
        spec = newSpec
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
        stopReason = reason
        endElapsedMs = scheduler.nowElapsedMs()
        currentPercent = 0
        publish()

        val stoppingId = sessionId
        var completed = false
        val complete: (StopConfirmation) -> Unit = complete@{ confirmation ->
            if (completed || phase != SessionPhase.STOPPING || sessionId != stoppingId) return@complete
            completed = true
            finish(confirmation)
        }
        val device = adapter
        if (device == null || device.linkState != DeviceLinkState.READY) {
            complete(StopConfirmation.UNCONFIRMED)
            return
        }
        stopGuardTask = scheduler.postDelayed(STOP_GUARD_MS) { complete(StopConfirmation.UNCONFIRMED) }
        device.stop { confirmation ->
            if (scheduler.isOnSchedulerThread()) complete(confirmation) else scheduler.post { complete(confirmation) }
        }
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

        val requested = PatternEngine.levelAt(currentSpec, elapsed)
        val step = SafetyController.clampLevel(requested, currentLimits.intensityCap, capabilities.maxIntensityStep)
        if (step != lastStep) {
            device.setIntensity(token, step)
            lastStep = step
        }
        val percent = step * 100 / capabilities.maxIntensityStep
        recorder.record(elapsed, percent)
        if (percent != currentPercent) {
            currentPercent = percent
            publish()
        }
        if (elapsed - lastCheckpointElapsed >= CHECKPOINT_INTERVAL_MS) {
            lastCheckpointElapsed = elapsed
            listener?.onCheckpoint(snapshot())
        }
        tickTask = scheduler.postDelayed(tickIntervalMs) { tick(token) }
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
        const val DEFAULT_TICK_MS = 250L
        const val STOP_GUARD_MS = 4_000L
        const val CHECKPOINT_INTERVAL_MS = 30_000L
        const val MAX_GRAPH_POINTS = 240
        const val MAX_NAME_LENGTH = 64
    }
}
