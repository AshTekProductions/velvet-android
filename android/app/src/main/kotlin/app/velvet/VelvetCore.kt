package app.velvet

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import app.velvet.bluetooth.BleScanner
import app.velvet.bluetooth.DeviceHub
import app.velvet.bluetooth.DiscoveredDevice
import app.velvet.bluetooth.ScanStatus
import app.velvet.core.SafetyController
import app.velvet.core.Cancellable
import app.velvet.core.CommandKind
import app.velvet.core.CommandStage
import app.velvet.resonance.AnalysisHub
import app.velvet.resonance.MusicClock
import app.velvet.resonance.MusicFollower
import app.velvet.core.PatternSpec
import app.velvet.core.SessionLimits
import app.velvet.core.SessionRecord
import app.velvet.core.SessionRuntime
import app.velvet.core.SessionSnapshot
import app.velvet.core.StartRequest
import app.velvet.core.StartResult
import app.velvet.core.StopConfirmation
import app.velvet.core.StopReason
import app.velvet.core.UpdateInterlock
import app.velvet.platform.AdapterPower
import app.velvet.platform.BatteryMonitor
import app.velvet.platform.BluetoothActivation
import app.velvet.platform.BluetoothPowerMonitor
import app.velvet.platform.HandlerScheduler
import app.velvet.platform.SessionCodec
import app.velvet.platform.SessionOutbox
import app.velvet.service.SessionNotifications
import app.velvet.service.SessionService
import app.velvet.update.UpdateGate
import app.velvet.update.Updater
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Process-wide owner of the session core. Independent of the Flutter UI: the
 * notification stop action, the service and the UI all talk to this object.
 *
 * Threading: all session and device state lives on the "velvet-core" thread.
 * Public methods may be called from any thread and post work there. Results
 * and events are delivered on the main thread.
 */
class VelvetCore private constructor(private val app: Context) {
    private val coreThread = HandlerThread("velvet-core", Process.THREAD_PRIORITY_FOREGROUND).apply { start() }
    private val scheduler = HandlerScheduler(Handler(coreThread.looper))
    private val main = Handler(Looper.getMainLooper())
    private val io: ExecutorService = Executors.newSingleThreadExecutor { r -> Thread(r, "velvet-io").apply { isDaemon = true } }

    val notifications = SessionNotifications(app)
    private val outbox = SessionOutbox(app)
    private val runtime = SessionRuntime(
        scheduler,
        { UUID.randomUUID().toString() },
        music = MusicFollower(),
    )

    /**
     * Told on the main thread, first in its queue, whenever Pineapples is
     * pressed (Echo cancels voice playback here). Registered once per process.
     */
    private val emergencyListeners = java.util.concurrent.CopyOnWriteArrayList<() -> Unit>()

    /** Extra diagnostics sections (Echo, audio routing), read on request only. */
    private val diagnosticsProviders = java.util.concurrent.CopyOnWriteArrayList<() -> Map<String, Any?>>()

    fun addEmergencyListener(listener: () -> Unit) {
        emergencyListeners += listener
    }

    fun addDiagnosticsProvider(provider: () -> Map<String, Any?>) {
        diagnosticsProviders += provider
    }
    private val hub = DeviceHub(app, scheduler, runtime) { publishState() }
    private val scanner = BleScanner(app, scheduler, ::onScanUpdate)
    private val battery = BatteryMonitor(app, scheduler, ::onPhoneBattery)

    /** "Turn Bluetooth on" coordination. Process-wide so it survives activity recreation. Main thread only. */
    val bluetoothActivation = BluetoothActivation(HandlerScheduler(main))
    private val bluetoothPower = BluetoothPowerMonitor(app, main) { power ->
        bluetoothActivation.onAdapterPower(power)
        if (power == AdapterPower.TURNING_OFF || power == AdapterPower.OFF) {
            scheduler.post { scanner.onBluetoothOff() }
        }
    }

    @Volatile private var sessionActive = false
    @Volatile private var activeLimitMs = 0L
    @Volatile private var activeStartedElapsed = 0L
    @Volatile private var uiVisible = false
    @Volatile private var stateListening = false

    private var stateSink: ((Map<String, Any?>) -> Unit)? = null
    private var scanSink: ((Map<String, Any?>) -> Unit)? = null
    private var pendingPublish: Cancellable? = null
    private var lastPhoneBattery: Int? = null
    private var idleDisconnect: Cancellable? = null
    private val afterStop = mutableListOf<(SessionSnapshot) -> Unit>()

    /** Guards session start against update operations (see [UpdateGate]). */
    private val interlock = UpdateInterlock()

    /** A device stop was never acknowledged; the person must switch the device off by hand. */
    @Volatile private var manualSwitchOffPending = false

    /** True if a previous process ended while a session was running. Reported once to the UI. */
    @Volatile private var interruptedSessionRecovered: Boolean = false

    init {
        notifications.ensureChannels()
        interruptedSessionRecovered = try {
            outbox.recoverInterruptedSession()
        } catch (e: java.io.IOException) {
            false
        } catch (e: java.security.GeneralSecurityException) {
            false
        }
        // A session cut short by process death was never confirmed stopped.
        manualSwitchOffPending = interruptedSessionRecovered
        runtime.listener = RuntimeListener()
        bluetoothPower.register()
    }

    /** Current adapter power. Any thread. */
    fun bluetoothPower(): AdapterPower = bluetoothPower.current()

    /** The updater's narrow, safety-preserving view of the core. Sends no device commands. */
    val updateGate: UpdateGate = object : UpdateGate {
        override fun sessionBusy(): Boolean = sessionActive

        override fun stopUnconfirmed(): Boolean = manualSwitchOffPending

        override fun acknowledgeDeviceOff() {
            manualSwitchOffPending = false
        }

        override fun tryBeginUpdate(): Boolean = interlock.tryBeginUpdate { sessionActive }

        override fun endUpdate() = interlock.endUpdate()
    }

    // ---- Queries -------------------------------------------------------------------------

    fun isSessionActive(): Boolean = sessionActive

    fun activeLimitMs(): Long = activeLimitMs

    fun activeElapsedMs(): Long =
        if (sessionActive) android.os.SystemClock.elapsedRealtime() - activeStartedElapsed else 0L

    fun currentState(callback: (Map<String, Any?>) -> Unit) {
        scheduler.post {
            val state = buildState()
            main.post { callback(state) }
        }
    }

    /**
     * Developer diagnostics: model, channels, link health, interlocks and the
     * last termination. Read on request only (nothing is collected in the
     * background) and never includes addresses, names or session content.
     */
    fun diagnostics(callback: (Map<String, Any?>) -> Unit) {
        scheduler.post {
            val device = hub.snapshot()
            val link = hub.linkDiagnostics()
            val session = runtime.snapshot()
            val map = mapOf(
                "linkState" to device.linkState.name,
                "modelName" to device.modelName,
                "modelCode" to device.modelCode,
                "firmware" to link?.firmware,
                "safetyValidated" to device.capabilities?.safetyValidated,
                "channels" to device.capabilities?.channels?.map {
                    mapOf("label" to it.label, "kind" to it.kind.name, "maxStep" to it.maxStep, "placement" to it.placement)
                },
                "link" to link?.let {
                    mapOf(
                        "lastAckLatencyMs" to it.lastAckLatencyMs,
                        "averageAckLatencyMs" to it.averageAckLatencyMs,
                        "maxAckLatencyMs" to it.maxAckLatencyMs,
                        "acknowledgedCommands" to it.acknowledgedCommands,
                        "acknowledgementFailures" to it.acknowledgementFailures,
                        "writeFailures" to it.writeFailures,
                        "supersededFrames" to it.supersededFrames,
                        "queueDepth" to it.queueDepth,
                        "outputFaulted" to it.outputFaulted,
                        "acknowledgementMode" to it.acknowledgementMode,
                        "sentWithoutAcknowledgement" to it.sentWithoutAcknowledgement,
                        "missedCheckIns" to it.missedCheckIns,
                    )
                },
                "lastDeviceError" to device.error,
                "sessionPhase" to session.phase.name,
                "lastStopReason" to session.stopReason?.name,
                "lastStopConfirmation" to session.stopConfirmation?.name,
                "updateInProgress" to interlock.updateInProgress,
                "manualSwitchOffPending" to manualSwitchOffPending,
                "phoneBatteryPercent" to lastPhoneBattery,
                "lowBatteryCutoffPercent" to SafetyController.LOW_BATTERY_PERCENT,
                "absoluteMaxSessionMs" to SafetyController.ABSOLUTE_MAX_SESSION_MS,
                "musicOnPhysicalDevices" to (device.capabilities?.safetyValidated == true && !device.simulated),
                "followMusicAvailable" to SafetyController.musicAllowed(device.simulated, device.capabilities?.safetyValidated == true),
                "simulated" to device.simulated,
                "stopInProgress" to hub.stopInProgress(),
                "runtime" to runtimeDiagnostics(),
            )
            val extras = diagnosticsProviders.map { it() }
            main.post {
                // Extra sections (Echo, audio routing) read only thread-safe state.
                callback(map + mapOf("extras" to extras))
            }
        }
    }

    /** Core thread. Bounded: every list comes from a fixed-size ring. */
    private fun runtimeDiagnostics(): Map<String, Any?> {
        val d = runtime.diagnostics
        val session = runtime.snapshot()
        val pattern = runtime.lastPatternState
        val clock = MusicClock.shared.snapshot
        val hubShared = AnalysisHub.shared
        return mapOf(
            "spec" to session.spec?.let(SessionCodec::specToMap),
            "source" to runtime.source?.name,
            "elapsedMs" to session.elapsedMs,
            "effectiveLimitMs" to session.effectiveLimitMs,
            "capPercent" to session.capPercent,
            "channelPercents" to session.channelPercents,
            "standaloneStop" to session.standaloneStop,
            "pattern" to pattern?.let {
                mapOf(
                    "buildProgress" to it.buildProgress,
                    "buildLevel" to it.buildLevel,
                    "cycleIndex" to it.cycleIndex,
                    "cyclePhase" to it.cyclePhase,
                    "flowFactor" to it.flowFactor,
                    "textureFactor" to it.textureFactor,
                    "surge" to it.surge,
                    "level" to it.level,
                )
            },
            "music" to mapOf(
                "status" to runtime.musicStatus,
                "framesUsed" to runtime.musicFramesUsed,
                "hitsUsed" to runtime.musicHitsUsed,
                "playing" to clock.playing,
                "loaded" to (clock.mediaId != null),
                "positionMs" to MusicClock.shared.positionUs() / 1000,
                "analysisFrames" to hubShared.committedFrames,
                "analysisHeld" to hubShared.size(),
                "newestAnalysisMs" to hubShared.newestPositionUs / 1000,
            ),
            "counts" to CommandKind.values().associate { kind ->
                kind.name to CommandStage.values().associate { stage -> stage.name to d.count(kind, stage) }
            },
            "commands" to d.commands.toList().takeLast(120).map {
                mapOf("t" to it.atMs, "stage" to it.stage.name, "kind" to it.kind.name, "text" to it.text)
            },
            "outputs" to d.outputs.toList().map { mapOf("t" to it.atMs, "req" to it.requested, "out" to it.output) },
            "stops" to d.stops.toList().map { mapOf("t" to it.atMs, "text" to it.text) },
            "transitions" to d.transitions.toList().map { mapOf("t" to it.atMs, "text" to it.text) },
            "errors" to d.errors.toList().map { mapOf("t" to it.atMs, "text" to it.text) },
            "now" to scheduler.nowElapsedMs(),
        )
    }

    /** Local plain-text report of the latest connection attempt, or null. Read on request only. */
    fun connectionReport(callback: (String?) -> Unit) {
        scheduler.post {
            val report = hub.connectionReport()
            main.post { callback(report) }
        }
    }

    // ---- Session control -----------------------------------------------------------------

    /** Highest priority: runs before any other queued core work. Safe from any thread. */
    fun requestStop(reason: StopReason) {
        scheduler.postAtFront { runtime.stop(reason) }
    }

    /**
     * Pineapples, from any screen, the notification or the lock screen. One
     * press always acts: it ends a running session, or with no session it
     * still tells an identified device to stop; and it cancels voice playback.
     * Each part is posted ahead of all other queued work on its own thread,
     * so nothing (smoothing, audio, UI updates) can delay it.
     */
    /**
     * Pineapples. [touchUptimeMs] is the touch event's time on the
     * [SystemClock.uptimeMillis] clock (Android stamps MotionEvents with it),
     * so the time from touch to here can be recorded for diagnostics.
     */
    fun emergencyStop(touchUptimeMs: Long? = null) {
        val inputLatency = touchUptimeMs?.let { SystemClock.uptimeMillis() - it }?.takeIf { it in 0..10_000 }
        scheduler.postAtFront { runtime.emergencyStop(inputLatency) }
        main.postAtFrontOfQueue { emergencyListeners.forEach { it() } }
    }

    /** Connect the simulated device (developer tool; never transmits anything). */
    fun connectSimulated(callback: (String?) -> Unit) {
        scheduler.post {
            scanner.stop()
            val error = hub.connectSimulated()
            main.post { callback(error) }
        }
    }

    fun startSession(request: StartRequest, callback: (StartResult) -> Unit) {
        scheduler.post {
            // Fresh reading right before the decision; no polling.
            battery.readNow()?.let { onPhoneBattery(it) }
            // Atomic with [UpdateGate.tryBeginUpdate]: never start while an update runs.
            val result = interlock.startSession { runtime.start(request) }
            main.post { callback(result) }
        }
    }

    fun updateSpec(spec: PatternSpec) {
        scheduler.post { runtime.updateSpec(spec) }
    }

    fun updateLimits(limits: SessionLimits) {
        scheduler.post { runtime.updateLimits(limits) }
    }

    // ---- Devices -------------------------------------------------------------------------

    fun startScan(callback: (String?) -> Unit) {
        scheduler.post {
            val error = scanner.start()
            main.post { callback(error) }
        }
    }

    fun stopScan() {
        scheduler.post { scanner.stop() }
    }

    fun connect(address: String, name: String?, callback: (String?) -> Unit) {
        scheduler.post {
            scanner.stop()
            val error = hub.connect(address, name)
            main.post { callback(error) }
        }
    }

    fun disconnect(callback: (String?) -> Unit) {
        scheduler.post {
            val error = hub.disconnect()
            main.post { callback(error) }
        }
    }

    // ---- Data management -----------------------------------------------------------------

    fun drainOutbox(callback: (SessionOutbox.DrainResult) -> Unit) {
        io.execute {
            val result = outbox.drain()
            main.post { callback(result) }
        }
    }

    fun acknowledgeOutbox(ids: List<String>, callback: () -> Unit) {
        io.execute {
            outbox.acknowledge(ids)
            main.post(callback)
        }
    }

    fun consumeInterruptedFlag(): Boolean {
        val value = interruptedSessionRecovered
        interruptedSessionRecovered = false
        return value
    }

    /**
     * Stop any session with [reason], wait for the stop to resolve, disconnect,
     * then report the stop confirmation (null if no session was running).
     */
    fun stopAndRelease(reason: StopReason, wipeNative: Boolean, callback: (StopConfirmation?) -> Unit) {
        scheduler.postAtFront {
            val wasBusy = runtime.isBusy
            runtime.stop(reason)
            whenStopped { snapshot ->
                scanner.stop()
                hub.forceDisconnect()
                val confirmation = if (wasBusy) snapshot.stopConfirmation else null
                if (wipeNative) {
                    Updater.shutdown()
                    io.execute {
                        outbox.wipe()
                        main.post { callback(confirmation) }
                    }
                } else {
                    main.post { callback(confirmation) }
                }
            }
        }
    }

    // ---- UI lifecycle --------------------------------------------------------------------

    /** Main thread. The publish itself is confined to the core thread. */
    fun setStateSink(sink: ((Map<String, Any?>) -> Unit)?) {
        stateSink = sink
        stateListening = sink != null
        if (sink != null) scheduler.post { publishState() }
    }

    fun setScanSink(sink: ((Map<String, Any?>) -> Unit)?) {
        scanSink = sink
        if (sink == null) stopScan()
    }

    /**
     * Clears the sinks only if they are still [state] and [scan]. A destroyed
     * activity must never detach the streams of the activity that replaced it.
     */
    fun releaseSinks(state: ((Map<String, Any?>) -> Unit)?, scan: ((Map<String, Any?>) -> Unit)?) {
        if (state != null && stateSink === state) setStateSink(null)
        if (scan != null && scanSink === scan) setScanSink(null)
    }

    /** Called from the activity. Stops scanning when hidden and drops an idle link after a grace period. */
    fun onUiVisibilityChanged(visible: Boolean) {
        uiVisible = visible
        scheduler.post {
            idleDisconnect?.cancel()
            idleDisconnect = null
            if (visible) {
                notifications.cancelReminder()
                // Bring the screen up to date at once rather than after the hidden interval.
                pendingPublish?.cancel()
                pendingPublish = null
                publishState()
                return@post
            }
            scanner.stop()
            idleDisconnect = scheduler.postDelayed(IDLE_DISCONNECT_MS) {
                if (!runtime.isBusy && !uiVisible) hub.forceDisconnect()
            }
        }
    }

    /** True while a session runs on the simulated device: nothing physical to supervise. */
    @Volatile private var simulatedSession = false

    /**
     * The session's foreground service could not run. On a real device the session
     * ends: it must never run unsupervised. On the simulated device nothing physical
     * is driven, so the session continues while Velvet is open, and diagnostics say why.
     */
    fun onForegroundUnavailable() {
        if (simulatedSession) {
            scheduler.post {
                runtime.diagnostics.error(
                    "Foreground service refused by Android (Bluetooth permission not granted): " +
                        "simulated session continues only while Velvet is open",
                )
            }
        } else {
            requestStop(StopReason.SERVICE_UNAVAILABLE)
        }
    }

    fun onServiceDestroyed() {
        if (simulatedSession) return
        scheduler.postAtFront { runtime.stop(StopReason.SERVICE_UNAVAILABLE) }
    }

    // ---- Internals (core thread) ----------------------------------------------------------

    private fun whenStopped(action: (SessionSnapshot) -> Unit) {
        if (runtime.isBusy) afterStop += action else action(runtime.snapshot())
    }

    private fun onPhoneBattery(percent: Int) {
        lastPhoneBattery = percent
        runtime.onPhoneBattery(percent)
        publishState()
    }

    private fun onScanUpdate(status: ScanStatus, devices: List<DiscoveredDevice>, error: String?) {
        val map = mapOf(
            "status" to status.name,
            "error" to error,
            "devices" to devices.map {
                mapOf("address" to it.address, "name" to it.name, "rssi" to it.rssi, "protocol" to it.protocol)
            },
        )
        main.post { scanSink?.invoke(map) }
    }

    private fun publishState() {
        if (!stateListening || pendingPublish != null) return
        // While no Velvet screen is visible nobody is looking at this state, so it is
        // published far less often. No safety decision depends on publishing.
        val delay = if (uiVisible) PUBLISH_COALESCE_MS else HIDDEN_PUBLISH_INTERVAL_MS
        pendingPublish = scheduler.postDelayed(delay) {
            pendingPublish = null
            val state = buildState()
            main.post { stateSink?.invoke(state) }
        }
    }

    private fun buildState(): Map<String, Any?> {
        if (!sessionActive) battery.readNow()?.let { lastPhoneBattery = it }
        return mapOf(
            "session" to SessionCodec.snapshotToMap(runtime.snapshot()),
            "device" to SessionCodec.deviceToMap(hub.snapshot()),
            "phoneBattery" to lastPhoneBattery,
        )
    }

    private inner class RuntimeListener : SessionRuntime.Listener {
        override fun onSnapshot(snapshot: SessionSnapshot) = publishState()

        override fun onSessionStarted(snapshot: SessionSnapshot) {
            activeLimitMs = snapshot.effectiveLimitMs
            activeStartedElapsed = scheduler.nowElapsedMs() - snapshot.elapsedMs
            sessionActive = true
            simulatedSession = hub.snapshot().simulated
            battery.start()
            hub.onSessionStarted()
            io.execute { writeMarkerSafely(snapshot) }
            main.post {
                try {
                    SessionService.start(app)
                } catch (e: RuntimeException) {
                    onForegroundUnavailable()
                }
            }
        }

        override fun onSessionFinished(record: SessionRecord, snapshot: SessionSnapshot) {
            sessionActive = false
            simulatedSession = false
            battery.stop()
            hub.onSessionEnded()
            io.execute {
                try {
                    outbox.write(record)
                    outbox.clearMarker()
                } catch (e: java.io.IOException) {
                    // Marker is kept, so the session is still reported (as interrupted) next launch.
                } catch (e: java.security.GeneralSecurityException) {
                    // As above.
                }
            }
            main.post {
                SessionService.shutdownIfRunning()
                notifications.cancelReminder()
                val userInitiated = record.stopReason == StopReason.EMERGENCY_STOP ||
                    record.stopReason == StopReason.NOTIFICATION_STOP ||
                    record.stopReason == StopReason.PROFILE_CHANGE ||
                    record.stopReason == StopReason.WELLBEING_STOP ||
                    record.stopReason == StopReason.DATA_WIPE ||
                    record.stopReason == StopReason.UNINSTALL
                val needsWarning = record.stopConfirmation != StopConfirmation.ACKNOWLEDGED
                if (needsWarning) manualSwitchOffPending = true
                if (!uiVisible && (!userInitiated || needsWarning)) {
                    notifications.postSessionEnded(record.stopReason, record.stopConfirmation)
                }
            }
            val actions = afterStop.toList()
            afterStop.clear()
            actions.forEach { it(snapshot) }
        }

        override fun onBreakReminder(count: Int) {
            main.post { if (!uiVisible) notifications.postBreakReminder() }
        }

        override fun onCheckpoint(snapshot: SessionSnapshot) {
            io.execute { writeMarkerSafely(snapshot) }
        }
    }

    private fun writeMarkerSafely(snapshot: SessionSnapshot) {
        try {
            outbox.writeMarker(snapshot)
        } catch (e: java.io.IOException) {
            // Crash recovery is best effort; the live session is unaffected.
        } catch (e: java.security.GeneralSecurityException) {
            // As above.
        }
    }

    companion object {
        private const val PUBLISH_COALESCE_MS = 100L
        private const val HIDDEN_PUBLISH_INTERVAL_MS = 2_000L
        private const val IDLE_DISCONNECT_MS = 2L * 60L * 1000L

        @Volatile
        private var instance: VelvetCore? = null

        fun get(context: Context): VelvetCore =
            instance ?: synchronized(this) {
                instance ?: VelvetCore(context.applicationContext).also { instance = it }
            }
    }
}
