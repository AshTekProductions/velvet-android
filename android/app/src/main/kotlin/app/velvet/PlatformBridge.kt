package app.velvet

import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import app.velvet.bluetooth.lovense.LovenseModels
import app.velvet.core.StartRequest
import app.velvet.core.StartResult
import app.velvet.core.StopReason
import app.velvet.platform.AdapterPower
import app.velvet.platform.BluetoothPermissions
import app.velvet.platform.SessionCodec
import app.velvet.security.BackupCrypto
import app.velvet.update.UpdateCoordinator
import app.velvet.update.Updater
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Method/event channels between Flutter and the native core. Holds no
 * session state itself; everything is delegated to [VelvetCore].
 */
class PlatformBridge(private val activity: MainActivity) {
    private val core = VelvetCore.get(activity)
    private val updater: UpdateCoordinator = Updater.get(activity, core.updateGate)
    private val main = Handler(Looper.getMainLooper())
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { r -> Thread(r, "velvet-bridge").apply { isDaemon = true } }

    private var pendingPermission: MethodChannel.Result? = null
    private var pendingCreate: Pair<MethodChannel.Result, ByteArray>? = null
    private var pendingOpen: MethodChannel.Result? = null

    // The stream sinks this bridge installed, so detach only removes its own.
    private var stateSink: ((Map<String, Any?>) -> Unit)? = null
    private var scanSink: ((Map<String, Any?>) -> Unit)? = null

    private val permissionLauncher: ActivityResultLauncher<Array<String>> =
        activity.registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { grants ->
            pendingPermission?.success(grants.values.all { it })
            pendingPermission = null
        }

    private val enableBluetoothLauncher: ActivityResultLauncher<Intent> =
        activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
            // May be delivered to a recreated activity. The process-wide coordinator
            // still answers every caller, and only once the adapter is really on.
            core.bluetoothActivation.onPromptResult(result.resultCode == Activity.RESULT_OK, core.bluetoothPower())
        }

    private val createDocumentLauncher: ActivityResultLauncher<String> =
        activity.registerForActivityResult(ActivityResultContracts.CreateDocument(BACKUP_MIME)) { uri ->
            val pending = pendingCreate ?: return@registerForActivityResult
            pendingCreate = null
            if (uri == null) pending.first.success(false) else writeDocument(uri, pending.second, pending.first)
        }

    private val openDocumentLauncher: ActivityResultLauncher<Array<String>> =
        activity.registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            val pending = pendingOpen ?: return@registerForActivityResult
            pendingOpen = null
            if (uri == null) pending.success(null) else readDocument(uri, pending)
        }

    fun attach(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, CORE_CHANNEL).setMethodCallHandler(::onCoreCall)
        MethodChannel(messenger, SYSTEM_CHANNEL).setMethodCallHandler(::onSystemCall)
        EventChannel(messenger, STATE_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                val sink: (Map<String, Any?>) -> Unit = { events.success(it) }
                stateSink = sink
                core.setStateSink(sink)
            }

            override fun onCancel(arguments: Any?) {
                core.releaseSinks(stateSink, null)
                stateSink = null
            }
        })
        MethodChannel(messenger, UPDATE_CHANNEL).setMethodCallHandler(::onUpdateCall)
        EventChannel(messenger, UPDATE_STATE_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                Updater.setSink { events.success(it) }
                events.success(updater.status().toMap())
            }

            override fun onCancel(arguments: Any?) {
                Updater.setSink(null)
            }
        })
        EventChannel(messenger, SCAN_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                val sink: (Map<String, Any?>) -> Unit = { events.success(it) }
                scanSink = sink
                core.setScanSink(sink)
            }

            override fun onCancel(arguments: Any?) {
                core.releaseSinks(null, scanSink)
                scanSink = null
            }
        })
    }

    fun detach() {
        // Leaving Velvet ends any network access (cancels a check or download).
        updater.goOffline()
        Updater.setSink(null)
        core.releaseSinks(stateSink, scanSink)
        stateSink = null
        scanSink = null
        worker.shutdown()
    }

    /** Update commands only. No call carries profile, session, device or settings data. */
    private fun onUpdateCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(updater.status().toMap())
            "setConnectivity" -> {
                if (call.argument<Boolean>("enabled") == true) updater.enableConnectivity() else updater.goOffline()
                result.success(null)
            }
            "check" -> result.success(updater.check())
            "download" -> result.success(updater.download(call.argument<Boolean>("deviceOffConfirmed") == true))
            "install" -> result.success(updater.install())
            "cancel" -> {
                updater.cancel()
                result.success(null)
            }
            "openInstallPermissionSettings" -> {
                activity.startActivity(
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")),
                )
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun onCoreCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "getState" -> core.currentState { result.success(it) }
                "diagnostics" -> core.diagnostics { result.success(it) }
                "connectionReport" -> core.connectionReport { result.success(it) }
                "deviceCatalogue" -> result.success(
                    LovenseModels.ALL.map { m ->
                        mapOf(
                            "identifier" to m.identifier,
                            "name" to m.name,
                            "alsoCovers" to m.alsoCovers,
                            "status" to m.status.name,
                            "vibrationMotors" to m.vibrationMotors,
                            "channels" to m.channels.mapIndexed { i, c ->
                                mapOf(
                                    "label" to c.label,
                                    "address" to m.channelAddresses[i],
                                    "placement" to c.placement,
                                )
                            },
                            "minFirmware" to m.minFirmware,
                            "notes" to m.notes,
                        )
                    },
                )
                "startSession" -> startSession(call, result)
                "updateSpec" -> {
                    core.updateSpec(SessionCodec.specFromMap(call.argument<Map<String, Any?>>("spec")!!))
                    result.success(null)
                }
                "updateLimits" -> {
                    core.updateLimits(SessionCodec.limitsFromMap(call.argument<Map<String, Any?>>("limits")!!))
                    result.success(null)
                }
                "emergencyStop" -> {
                    core.emergencyStop(call.argument<Number>("touchUptimeMs")?.toLong())
                    result.success(null)
                }
                "stopForReason" -> {
                    // Only user-initiated reasons may come from the UI; safety reasons are native-only.
                    val reason = when (call.argument<String>("reason")) {
                        "PROFILE_CHANGE" -> StopReason.PROFILE_CHANGE
                        "WELLBEING_STOP" -> StopReason.WELLBEING_STOP
                        else -> StopReason.EMERGENCY_STOP
                    }
                    core.requestStop(reason)
                    result.success(null)
                }
                "startScan" -> core.startScan { result.success(it) }
                "stopScan" -> {
                    core.stopScan()
                    result.success(null)
                }
                "connect" -> core.connect(call.argument<String>("address")!!, call.argument<String>("name")) { result.success(it) }
                "connectSimulated" -> core.connectSimulated { result.success(it) }
                "disconnect" -> core.disconnect { result.success(it) }
                "drainOutbox" -> core.drainOutbox { drained ->
                    result.success(
                        mapOf(
                            "records" to drained.records.map { mapOf("id" to it.id, "json" to it.json) },
                            "unreadable" to drained.unreadable,
                        ),
                    )
                }
                "ackOutbox" -> core.acknowledgeOutbox(call.argument<List<String>>("ids")!!) { result.success(null) }
                "consumeInterrupted" -> result.success(core.consumeInterruptedFlag())
                "releaseForWipe" -> core.stopAndRelease(StopReason.DATA_WIPE, wipeNative = true) { result.success(it?.name) }
                "releaseForUninstall" -> core.stopAndRelease(StopReason.UNINSTALL, wipeNative = false) { result.success(it?.name) }
                else -> result.notImplemented()
            }
        } catch (e: IllegalArgumentException) {
            result.error("INVALID_ARGUMENT", e.message, null)
        } catch (e: ClassCastException) {
            result.error("INVALID_ARGUMENT", "Unexpected argument type", null)
        } catch (e: NullPointerException) {
            result.error("INVALID_ARGUMENT", "Missing argument", null)
        }
    }

    private fun startSession(call: MethodCall, result: MethodChannel.Result) {
        val request = StartRequest(
            sessionName = call.argument<String>("name")!!,
            spec = SessionCodec.specFromMap(call.argument<Map<String, Any?>>("spec")!!),
            limits = SessionCodec.limitsFromMap(call.argument<Map<String, Any?>>("limits")!!),
            transition = SessionCodec.transitionFrom(call.argument<String>("transition")),
        )
        core.startSession(request) { outcome ->
            when (outcome) {
                is StartResult.Started -> result.success(mapOf("result" to "STARTED", "sessionId" to outcome.sessionId))
                is StartResult.Refused -> result.success(mapOf("result" to "REFUSED", "reason" to outcome.reason.name))
            }
        }
    }

    private fun onSystemCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "permissionStatus" -> result.success(permissionsFor(call.argument<String>("group"))?.let {
                BluetoothPermissions.allGranted(activity, it)
            })
            "requestPermissions" -> requestPermissions(call.argument<String>("group"), result)
            "bluetoothEnabled" -> result.success(bluetoothEnabled())
            "requestEnableBluetooth" -> requestEnableBluetooth(result)
            "locationServicesRequired" -> result.success(BluetoothPermissions.locationServicesRequired())
            "locationServicesEnabled" -> result.success(BluetoothPermissions.locationServicesEnabled(activity))
            "openLocationSettings" -> openSettings(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS), result)
            "openAppSettings" -> openSettings(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null)),
                result,
            )
            "setSecureWindow" -> {
                activity.setSecureWindow(call.argument<Boolean>("enabled") == true)
                result.success(null)
            }
            "setRecentsHidden" -> {
                activity.setRecentsHidden(call.argument<Boolean>("enabled") == true)
                result.success(null)
            }
            "createDocument" -> createDocument(call, result)
            "openDocument" -> openDocument(result)
            "encryptBackup" -> crypto(result) {
                BackupCrypto.encrypt(call.argument<ByteArray>("plain")!!, call.argument<String>("password")!!.toCharArray())
            }
            "decryptBackup" -> crypto(result) {
                BackupCrypto.decrypt(call.argument<ByteArray>("blob")!!, call.argument<String>("password")!!.toCharArray())
            }
            "openUninstall" -> openUninstall(result)
            "appInfo" -> result.success(appInfo())
            else -> result.notImplemented()
        }
    }

    private fun permissionsFor(group: String?): Array<String>? = when (group) {
        "scan" -> BluetoothPermissions.scanPermissions()
        "connect" -> BluetoothPermissions.connectPermissions()
        "notifications" -> BluetoothPermissions.notificationPermissions()
        else -> null
    }

    private fun requestPermissions(group: String?, result: MethodChannel.Result) {
        val permissions = permissionsFor(group) ?: return result.error("INVALID_ARGUMENT", "Unknown group", null)
        if (BluetoothPermissions.allGranted(activity, permissions)) return result.success(true)
        if (pendingPermission != null) return result.error("BUSY", "Permission request in progress", null)
        pendingPermission = result
        permissionLauncher.launch(permissions)
    }

    private fun bluetoothEnabled(): Boolean =
        activity.getSystemService(BluetoothManager::class.java)?.adapter?.isEnabled == true

    /**
     * Answers true only once Android reports the adapter fully on. One system
     * prompt at a time: repeated calls join the open prompt (see [BluetoothActivation]).
     */
    private fun requestEnableBluetooth(result: MethodChannel.Result) {
        val power = core.bluetoothPower()
        if (power != AdapterPower.ON && !BluetoothPermissions.canConnect(activity)) {
            return result.error("PERMISSION_DENIED", null, null)
        }
        val mustPrompt = core.bluetoothActivation.request(power) { on -> result.success(on) }
        if (!mustPrompt) return
        try {
            enableBluetoothLauncher.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE))
        } catch (e: SecurityException) {
            core.bluetoothActivation.onPromptFailed()
        } catch (e: android.content.ActivityNotFoundException) {
            core.bluetoothActivation.onPromptFailed()
        }
    }

    private fun openSettings(intent: Intent, result: MethodChannel.Result) {
        try {
            activity.startActivity(intent)
            result.success(true)
        } catch (e: android.content.ActivityNotFoundException) {
            result.success(false)
        }
    }

    private fun createDocument(call: MethodCall, result: MethodChannel.Result) {
        if (pendingCreate != null || pendingOpen != null) return result.error("BUSY", null, null)
        val bytes = call.argument<ByteArray>("bytes") ?: return result.error("INVALID_ARGUMENT", null, null)
        pendingCreate = Pair(result, bytes)
        createDocumentLauncher.launch(call.argument<String>("fileName") ?: "Velvet_Backup.velvet")
    }

    private fun openDocument(result: MethodChannel.Result) {
        if (pendingCreate != null || pendingOpen != null) return result.error("BUSY", null, null)
        pendingOpen = result
        // Many file managers do not know the .velvet type, so accept any; the content is validated.
        openDocumentLauncher.launch(arrayOf(BACKUP_MIME, "*/*"))
    }

    private fun writeDocument(uri: Uri, bytes: ByteArray, result: MethodChannel.Result) {
        worker.execute {
            val ok = try {
                activity.contentResolver.openOutputStream(uri, "wt")?.use { it.write(bytes) } != null
            } catch (e: IOException) {
                false
            } catch (e: SecurityException) {
                false
            }
            main.post { if (ok) result.success(true) else result.error("WRITE_FAILED", null, null) }
        }
    }

    private fun readDocument(uri: Uri, result: MethodChannel.Result) {
        worker.execute {
            val limit = BackupCrypto.MAX_PAYLOAD_BYTES + 4096
            var tooLarge = false
            val bytes = try {
                activity.contentResolver.openInputStream(uri)?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        if (out.size() + n > limit) {
                            tooLarge = true
                            break
                        }
                        out.write(buffer, 0, n)
                    }
                    out.toByteArray()
                }
            } catch (e: IOException) {
                null
            } catch (e: SecurityException) {
                null
            }
            main.post {
                when {
                    tooLarge -> result.error("TOO_LARGE", null, null)
                    bytes == null -> result.error("READ_FAILED", null, null)
                    else -> result.success(bytes)
                }
            }
        }
    }

    private fun crypto(result: MethodChannel.Result, block: () -> ByteArray) {
        worker.execute {
            val outcome: Result<ByteArray> = try {
                Result.success(block())
            } catch (e: BackupCrypto.BackupCryptoException) {
                Result.failure(e)
            } catch (e: NullPointerException) {
                Result.failure(IllegalArgumentException("Missing argument"))
            }
            main.post {
                outcome.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { e ->
                        val code = (e as? BackupCrypto.BackupCryptoException)?.failure?.name ?: "INVALID_ARGUMENT"
                        result.error(code, null, null)
                    },
                )
            }
        }
    }

    private fun openUninstall(result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_DELETE, Uri.parse("package:${activity.packageName}"))
        try {
            activity.startActivity(intent)
            result.success(true)
        } catch (e: android.content.ActivityNotFoundException) {
            openSettings(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null)),
                result,
            )
        }
    }

    private fun appInfo(): Map<String, Any> {
        val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        return mapOf(
            "versionName" to (info.versionName ?: ""),
            "versionCode" to code,
            "sdkInt" to Build.VERSION.SDK_INT,
            // Private storage that is never included in any system backup.
            "dataDir" to activity.noBackupFilesDir.absolutePath,
        )
    }

    companion object {
        const val CORE_CHANNEL = "app.velvet/core"
        const val SYSTEM_CHANNEL = "app.velvet/system"
        const val STATE_CHANNEL = "app.velvet/state"
        const val SCAN_CHANNEL = "app.velvet/scan"
        const val UPDATE_CHANNEL = "app.velvet/update"
        const val UPDATE_STATE_CHANNEL = "app.velvet/update/state"
        private const val BACKUP_MIME = "application/octet-stream"
    }
}
