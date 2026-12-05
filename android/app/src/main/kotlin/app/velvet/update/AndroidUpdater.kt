package app.velvet.update

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import app.velvet.BuildConfig
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors

/** Reads package name, version, minSdk and signing certificates from an APK file. */
class PackageManagerApkInspector(private val context: Context) : ApkInspector {
    override fun inspect(file: File): ApkInfo? {
        val pm = context.packageManager
        @Suppress("DEPRECATION")
        val info: PackageInfo = pm.getPackageArchiveInfo(
            file.path,
            PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES,
        ) ?: return null
        val certs = signerDigests(info)
        if (certs.isEmpty()) return null
        return ApkInfo(
            packageName = info.packageName,
            versionCode = info.longVersionCode,
            minSdk = info.applicationInfo?.minSdkVersion,
            signerCertSha256 = certs,
        )
    }

    companion object {
        fun signerDigests(info: PackageInfo): Set<String> {
            val signing = info.signingInfo
            @Suppress("DEPRECATION")
            val signatures = when {
                signing == null -> info.signatures?.toList().orEmpty()
                // Several signers would mean an unexpected signing setup: report all, reject later.
                signing.hasMultipleSigners() -> signing.apkContentsSigners.toList()
                else -> signing.signingCertificateHistory.takeLast(1)
            }
            return signatures.map { sig ->
                MessageDigest.getInstance("SHA-256").digest(sig.toByteArray()).joinToString("") { "%02x".format(it) }
            }.toSet()
        }

        fun installedApp(context: Context): InstalledApp {
            val info = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            return InstalledApp(
                packageName = context.packageName,
                versionCode = info.longVersionCode,
                versionName = info.versionName ?: "",
                signerCertSha256 = signerDigests(info),
                sdkInt = Build.VERSION.SDK_INT,
            )
        }
    }
}

class SharedPrefsUpdatePrefs(context: Context) : UpdatePrefs {
    private val prefs = context.getSharedPreferences("velvet_updater", Context.MODE_PRIVATE)

    override var lastCheckWallMs: Long?
        get() = prefs.getLong(KEY, -1).takeIf { it > 0 }
        set(value) {
            prefs.edit().apply { if (value == null) remove(KEY) else putLong(KEY, value) }.apply()
        }

    private companion object {
        const val KEY = "lastCheckWallMs"
    }
}

/**
 * Android's supported installation path: a PackageInstaller session committed
 * with an explicit, non-exported receiver. Android always shows its own
 * confirmation; nothing is bypassed.
 */
class SessionPackageInstaller(private val context: Context) : PackageInstallLauncher {
    override fun canRequestInstalls(): Boolean = context.packageManager.canRequestPackageInstalls()

    override fun install(apk: File, onOutcome: (InstallOutcome) -> Unit) {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            setSize(apk.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
        }
        val sessionId = installer.createSession(params)
        try {
            installer.openSession(sessionId).use { session ->
                FileInputStream(apk).use { input ->
                    session.openWrite("velvet.apk", 0, apk.length()).use { out ->
                        input.copyTo(out, 64 * 1024)
                        session.fsync(out)
                    }
                }
                pendingOutcome = onOutcome
                val intent = Intent(context, UpdateInstallReceiver::class.java).setPackage(context.packageName)
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                val pending = PendingIntent.getBroadcast(context, sessionId, intent, flags)
                session.commit(pending.intentSender)
            }
        } catch (e: IOException) {
            runCatching { installer.abandonSession(sessionId) }
            onOutcome(InstallOutcome.Failed("installer-io"))
        } catch (e: SecurityException) {
            runCatching { installer.abandonSession(sessionId) }
            onOutcome(InstallOutcome.Failed("install-permission"))
        }
    }

    companion object {
        @Volatile var pendingOutcome: ((InstallOutcome) -> Unit)? = null
    }
}

/** Receives PackageInstaller status. Not exported; only Android's installer calls it via our PendingIntent. */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val report = SessionPackageInstaller.pendingOutcome
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
                // Android's own confirmation screen. The person decides.
                context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            PackageInstaller.STATUS_SUCCESS -> report?.invoke(InstallOutcome.Succeeded)
            PackageInstaller.STATUS_FAILURE_ABORTED -> report?.invoke(InstallOutcome.Declined)
            PackageInstaller.STATUS_FAILURE_CONFLICT -> report?.invoke(InstallOutcome.Failed("install-conflict"))
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> report?.invoke(InstallOutcome.Failed("incompatible"))
            PackageInstaller.STATUS_FAILURE_STORAGE -> report?.invoke(InstallOutcome.Failed("insufficient-storage"))
            PackageInstaller.STATUS_FAILURE_INVALID -> report?.invoke(InstallOutcome.Failed("apk-invalid"))
            PackageInstaller.STATUS_FAILURE_BLOCKED -> report?.invoke(InstallOutcome.Failed("install-blocked"))
            else -> report?.invoke(InstallOutcome.Failed("install-failed"))
        }
    }
}

/** Process-wide updater wiring. Holds no reference to storage, profiles or devices. */
object Updater {
    @Volatile private var instance: UpdateCoordinator? = null
    @Volatile private var sink: ((Map<String, Any?>) -> Unit)? = null
    private val main = Handler(Looper.getMainLooper())

    fun endpoint(): UpdateEndpoint {
        val base = UpdateEndpoint.github(BuildConfig.UPDATE_REPOSITORY)
        // Staging builds only (never release): a local test server stands in for GitHub.
        if (BuildConfig.UPDATE_API_BASE_OVERRIDE.isEmpty()) return base
        return base.copy(
            apiBase = BuildConfig.UPDATE_API_BASE_OVERRIDE,
            allowedHosts = BuildConfig.UPDATE_HOSTS_OVERRIDE.split(',').map { it.trim() }.filter { it.isNotEmpty() }.toSet(),
            allowedPorts = setOf(BuildConfig.UPDATE_PORT_OVERRIDE),
        )
    }

    @Synchronized
    fun get(context: Context, gate: UpdateGate): UpdateCoordinator {
        instance?.let { return it }
        val app = context.applicationContext
        val endpoint = endpoint()
        val policy = NetworkPolicy(endpoint.allowedHosts, endpoint.allowedPorts)
        val installed = PackageManagerApkInspector.installedApp(app)
        val coordinator = UpdateCoordinator(
            endpoint = endpoint,
            policy = policy,
            http = PolicedHttpClient(policy, UrlConnectionTransport()),
            manifestVerifier = ManifestVerifier(BuildConfig.UPDATE_MANIFEST_PUBLIC_KEY),
            verifier = UpdateVerifier(BuildConfig.TRUSTED_SIGNING_CERT_SHA256, installed),
            installed = installed,
            inspector = PackageManagerApkInspector(app),
            store = DownloadStore(File(app.noBackupFilesDir, "updates")),
            installer = SessionPackageInstaller(app),
            gate = gate,
            prefs = SharedPrefsUpdatePrefs(app),
            worker = Executors.newSingleThreadExecutor { r -> Thread(r, "velvet-updater").apply { isDaemon = true } },
            onStatus = { status -> main.post { sink?.invoke(status.toMap()) } },
        )
        coordinator.onProcessStart()
        instance = coordinator
        return coordinator
    }

    fun setSink(newSink: ((Map<String, Any?>) -> Unit)?) {
        sink = newSink
    }

    /** Wipe All Data / Uninstall: stop any update work and remove its files. */
    fun shutdown() {
        instance?.cancel()
    }
}
