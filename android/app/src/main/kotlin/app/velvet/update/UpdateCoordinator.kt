package app.velvet.update

import java.io.File
import java.util.concurrent.Executor

/**
 * The updater's only view of the rest of Velvet. Deliberately narrow: it can ask
 * whether a session is busy and block new sessions, but it can never send device
 * commands, read storage, profiles, preferences or learning data.
 */
interface UpdateGate {
    fun sessionBusy(): Boolean

    /** True when a previous device stop was never acknowledged by the device. */
    fun stopUnconfirmed(): Boolean

    /** The person has confirmed they switched the device off by hand. */
    fun acknowledgeDeviceOff()

    /**
     * Atomically: fails if a session is active or stopping, otherwise marks an update
     * as in progress so the native core refuses to start sessions. Idempotent.
     */
    fun tryBeginUpdate(): Boolean

    /** Sessions may start again. */
    fun endUpdate()
}

sealed interface InstallOutcome {
    /** Android accepted the package; this process is about to be replaced. */
    data object Succeeded : InstallOutcome

    /** The person declined in Android's confirmation. */
    data object Declined : InstallOutcome

    data class Failed(val code: String) : InstallOutcome
}

/** Hands a verified APK to Android's package installer (with its own confirmation). */
interface PackageInstallLauncher {
    /** False if the person has not allowed Velvet to install updates yet. */
    fun canRequestInstalls(): Boolean

    fun install(apk: File, onOutcome: (InstallOutcome) -> Unit)
}

/** Persists only the time of the last successful check. Nothing personal. */
interface UpdatePrefs {
    var lastCheckWallMs: Long?
}

enum class UpdatePhase { IDLE, CHECKING, UP_TO_DATE, AVAILABLE, DOWNLOADING, VERIFYING, READY, INSTALLING, FAILED }

data class UpdateStatus(
    val online: Boolean,
    val configured: Boolean,
    val phase: UpdatePhase,
    val installedVersionName: String,
    val installedVersionCode: Long,
    val latest: ReleaseManifest?,
    val latestCompatible: Boolean,
    val downloadedBytes: Long,
    val lastCheckWallMs: Long?,
    val errorCode: String?,
    val sessionBusy: Boolean,
    val stopUnconfirmed: Boolean,
    val canRequestInstalls: Boolean,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "online" to online,
        "configured" to configured,
        "phase" to phase.name,
        "installedVersionName" to installedVersionName,
        "installedVersionCode" to installedVersionCode,
        "latest" to latest?.let {
            mapOf(
                "versionName" to it.versionName,
                "versionCode" to it.versionCode,
                "minSdk" to it.minSdk,
                "size" to it.apkSize,
                "notes" to it.releaseNotes,
                "publishedAt" to it.publishedAt,
            )
        },
        "latestCompatible" to latestCompatible,
        "downloadedBytes" to downloadedBytes,
        "lastCheckWallMs" to lastCheckWallMs,
        "errorCode" to errorCode,
        "sessionBusy" to sessionBusy,
        "stopUnconfirmed" to stopUnconfirmed,
        "canRequestInstalls" to canRequestInstalls,
    )
}

/**
 * Integrated updater. Connectivity is temporary: it is switched off automatically
 * after a check finds nothing, after a download completes, on cancel, on failure,
 * when the person chooses offline, before Android's installer takes over, and (by
 * construction) whenever the process restarts.
 */
class UpdateCoordinator(
    private val endpoint: UpdateEndpoint,
    private val policy: NetworkPolicy,
    private val http: PolicedHttpClient,
    private val manifestVerifier: ManifestVerifier,
    private val verifier: UpdateVerifier,
    private val installed: InstalledApp,
    private val inspector: ApkInspector,
    private val store: DownloadStore,
    private val installer: PackageInstallLauncher,
    private val gate: UpdateGate,
    private val prefs: UpdatePrefs,
    private val worker: Executor,
    private val clock: () -> Long = System::currentTimeMillis,
    private val onStatus: (UpdateStatus) -> Unit,
) {
    private val lock = Any()
    private var phase = UpdatePhase.IDLE
    private var latest: ReleaseManifest? = null
    private var assets: ReleaseAssets? = null
    private var readyApk: File? = null
    private var downloaded = 0L
    private var errorCode: String? = null

    @Volatile private var cancelRequested = false

    val configured: Boolean get() = endpoint.isConfigured && manifestVerifier.isConfigured

    /** Call once per process: removes leftovers (including after a successful update). */
    fun onProcessStart() {
        store.clear()
        publish()
    }

    fun status(): UpdateStatus = synchronized(lock) {
        val m = latest
        UpdateStatus(
            online = policy.enabled,
            configured = configured,
            phase = phase,
            installedVersionName = installed.versionName,
            installedVersionCode = installed.versionCode,
            latest = m,
            latestCompatible = m != null && verifier.isCompatible(m),
            downloadedBytes = downloaded,
            lastCheckWallMs = prefs.lastCheckWallMs,
            errorCode = errorCode,
            sessionBusy = gate.sessionBusy(),
            stopUnconfirmed = gate.stopUnconfirmed(),
            canRequestInstalls = installer.canRequestInstalls(),
        )
    }

    /** Explicit consent from the person. Never called automatically. */
    fun enableConnectivity() {
        policy.enable()
        synchronized(lock) { if (phase == UpdatePhase.FAILED || phase == UpdatePhase.UP_TO_DATE) reset() }
        publish()
    }

    /** "Return to offline mode" and every automatic return. Cancels network work. */
    fun goOffline() {
        val wasNetworking = synchronized(lock) { phase == UpdatePhase.CHECKING || phase == UpdatePhase.DOWNLOADING }
        if (wasNetworking) cancelRequested = true
        policy.disable()
        publish()
    }

    fun check(): String? {
        synchronized(lock) {
            if (!configured) return "not-configured"
            if (!policy.enabled) return "offline"
            if (phase in BUSY_PHASES) return "busy"
            reset()
            phase = UpdatePhase.CHECKING
            cancelRequested = false
        }
        publish()
        worker.execute(::runCheck)
        return null
    }

    fun download(deviceOffConfirmed: Boolean): String? {
        synchronized(lock) {
            if (phase != UpdatePhase.AVAILABLE) return "no-update"
            val m = latest ?: return "no-update"
            if (!verifier.isCompatible(m)) return "incompatible"
            if (!policy.enabled) return "offline"
        }
        if (gate.stopUnconfirmed()) {
            if (!deviceOffConfirmed) return "confirm-device-off"
        }
        if (!gate.tryBeginUpdate()) return "session-active"
        if (deviceOffConfirmed) gate.acknowledgeDeviceOff()
        synchronized(lock) {
            if (phase != UpdatePhase.AVAILABLE) {
                gate.endUpdate()
                return "busy"
            }
            phase = UpdatePhase.DOWNLOADING
            downloaded = 0
            errorCode = null
            cancelRequested = false
        }
        publish()
        worker.execute(::runDownload)
        return null
    }

    fun install(): String? {
        val apk: File
        val m: ReleaseManifest
        synchronized(lock) {
            if (phase != UpdatePhase.READY) return "not-ready"
            apk = readyApk ?: return "not-ready"
            m = latest ?: return "not-ready"
        }
        if (!installer.canRequestInstalls()) return "install-permission"
        if (!gate.tryBeginUpdate()) return "session-active"
        // Offline before Android's installer takes over: the new version starts
        // offline anyway (connectivity is never persisted), and so does this one.
        policy.disable()
        try {
            verifier.checkApk(apk, m, inspector) // re-check right before handover
        } catch (e: UpdateException) {
            fail(e.code)
            return e.code
        }
        synchronized(lock) { phase = UpdatePhase.INSTALLING }
        publish()
        try {
            installer.install(apk) { outcome -> onInstallOutcome(outcome) }
        } catch (e: RuntimeException) {
            onInstallOutcome(InstallOutcome.Failed("installer-unavailable"))
        }
        return null
    }

    /** Cancels whatever is happening, removes temporary files and goes offline. */
    fun cancel() {
        cancelRequested = true
        policy.disable()
        val clearNow = synchronized(lock) {
            val networking = phase == UpdatePhase.CHECKING || phase == UpdatePhase.DOWNLOADING || phase == UpdatePhase.VERIFYING
            if (!networking) {
                reset()
                phase = UpdatePhase.IDLE
            }
            !networking
        }
        if (clearNow) {
            store.clear()
            gate.endUpdate()
        }
        publish()
    }

    private fun runCheck() {
        try {
            val release = GithubReleaseParser.parse(
                http.fetch(endpoint.latestReleaseUrl, GithubReleaseParser.MAX_RELEASE_JSON_BYTES),
                policy,
            )
            val manifestBytes = http.fetch(release.manifestUrl, ReleaseManifest.MAX_MANIFEST_BYTES)
            val signature = http.fetch(release.signatureUrl, ReleaseManifest.MAX_SIGNATURE_BYTES)
            val m = manifestVerifier.verify(manifestBytes, signature)
            verifier.checkManifest(m)
            prefs.lastCheckWallMs = clock()
            val newer = verifier.isNewer(m)
            synchronized(lock) {
                if (cancelRequested) return finishCancelled()
                latest = if (newer) m else null
                assets = if (newer) release else null
                phase = if (newer) UpdatePhase.AVAILABLE else UpdatePhase.UP_TO_DATE
            }
            // Nothing to fetch: back to offline. Also when the update can't run here.
            if (!newer || !verifier.isCompatible(m)) policy.disable()
            publish()
        } catch (e: UpdateException) {
            if (cancelRequested) finishCancelled() else fail(e.code)
        } catch (e: NetworkPolicyException) {
            if (cancelRequested || e.code == "offline") finishCancelled() else fail(e.code)
        }
    }

    private fun runDownload() {
        val m: ReleaseManifest
        val apkUrl: String
        synchronized(lock) {
            m = latest ?: return fail("no-update")
            val asset = assets?.apks?.get(m.apkName) ?: return fail("apk-missing")
            if (asset.second >= 0 && asset.second != m.apkSize) return fail("size-mismatch")
            apkUrl = asset.first
        }
        try {
            val part = store.prepare(m)
            var lastPublished = 0L
            http.download(apkUrl, part, m.apkSize, { cancelRequested }) { bytes ->
                synchronized(lock) { downloaded = bytes }
                // Publish at most every ~1% to keep the UI cheap.
                if (bytes - lastPublished >= m.apkSize / 100 || bytes == m.apkSize) {
                    lastPublished = bytes
                    publish()
                }
            }
            // Network no longer needed.
            policy.disable()
            synchronized(lock) { phase = UpdatePhase.VERIFYING }
            publish()
            val ready = store.promote(m)
            verifier.checkApk(ready, m, inspector)
            synchronized(lock) {
                if (cancelRequested) return finishCancelled()
                readyApk = ready
                phase = UpdatePhase.READY
            }
            publish()
        } catch (e: UpdateException) {
            if (cancelRequested) finishCancelled() else fail(e.code)
        } catch (e: NetworkPolicyException) {
            if (cancelRequested || e.code == "offline") finishCancelled() else fail(e.code)
        } catch (e: java.io.IOException) {
            if (cancelRequested) finishCancelled() else fail("storage")
        }
    }

    private fun onInstallOutcome(outcome: InstallOutcome) {
        when (outcome) {
            InstallOutcome.Succeeded -> {
                // Android replaces this process. Leftover files are removed on next start.
                store.clear()
            }
            InstallOutcome.Declined -> {
                synchronized(lock) {
                    phase = UpdatePhase.READY
                    errorCode = "install-declined"
                }
                gate.endUpdate()
                publish()
            }
            is InstallOutcome.Failed -> fail(outcome.code)
        }
    }

    private fun finishCancelled() {
        store.clear()
        synchronized(lock) {
            reset()
            phase = UpdatePhase.IDLE
        }
        policy.disable()
        gate.endUpdate()
        publish()
    }

    private fun fail(code: String) {
        store.clear()
        synchronized(lock) {
            reset()
            phase = UpdatePhase.FAILED
            errorCode = code
        }
        policy.disable()
        gate.endUpdate()
        publish()
    }

    /** Caller holds [lock]. */
    private fun reset() {
        latest = null
        assets = null
        readyApk = null
        downloaded = 0
        errorCode = null
    }

    private fun publish() {
        onStatus(status())
    }

    companion object {
        private val BUSY_PHASES = setOf(
            UpdatePhase.CHECKING,
            UpdatePhase.DOWNLOADING,
            UpdatePhase.VERIFYING,
            UpdatePhase.READY,
            UpdatePhase.INSTALLING,
        )
    }
}
