package app.velvet.echo

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.FragmentActivity
import androidx.media3.common.util.UnstableApi
import app.velvet.VelvetCore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Flutter ↔ Echo. The engine lives for the whole process and is wired to
 * Pineapples once ([shared]); each activity only attaches its channels.
 */
@UnstableApi
class EchoBridge(private val activity: FragmentActivity) {
    private val main = Handler(Looper.getMainLooper())
    private val engine = shared(activity)
    private val importer = EchoImporter(activity.applicationContext)
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "echo-import").apply { isDaemon = true; priority = Thread.MIN_PRIORITY }
    }
    private var sink: EventChannel.EventSink? = null
    private var pendingPick: MethodChannel.Result? = null
    private var publishQueued = false

    private val picker: ActivityResultLauncher<Array<String>> =
        activity.registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            val result = pendingPick ?: return@registerForActivityResult
            pendingPick = null
            if (uri == null) return@registerForActivityResult result.success(null)
            worker.execute {
                val outcome = try {
                    importer.import(uri)
                } catch (e: EchoImporter.ImportException) {
                    mapOf("error" to e.code)
                } catch (_: Exception) {
                    mapOf("error" to "unreadable")
                }
                main.post { result.success(outcome) }
            }
        }

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHODS).setMethodCallHandler(::onCall)
        EventChannel(messenger, STATE).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events
                publish()
            }
            override fun onCancel(arguments: Any?) { sink = null }
        })
        engine.onChange = ::schedulePublish
    }

    fun detach() {
        engine.onChange = {}
        sink = null
        worker.shutdown()
        // Leaving Velvet's UI for good stops the voice: playback is only ever
        // something the person can see and stop.
        if (activity.isFinishing) engine.stopNow("closed")
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "directory" -> result.success(importer.directory.absolutePath)
            "pick" -> {
                if (pendingPick != null) return result.error("busy", null, null)
                pendingPick = result
                picker.launch(arrayOf("audio/*", "application/ogg"))
            }
            "delete" -> result.success(importer.delete(call.argument<String>("fileName") ?: ""))
            "prune" -> background(result) { importer.prune(call.argument<List<String>>("keep").orEmpty().toSet()) }
            "wipe" -> {
                engine.stopNow("wipe")
                background(result) { importer.wipe(); null }
            }
            "setMix" -> {
                engine.setMix(EchoMix.fromMap(call.arguments as? Map<*, *> ?: emptyMap<String, Any>()))
                result.success(null)
            }
            "play" -> {
                val clips = call.argument<List<Map<*, *>>>("clips").orEmpty().mapNotNull(EchoClip::fromMap)
                result.success(engine.play(clips, enqueue = call.argument<Boolean>("enqueue") == true))
            }
            "setClipDb" -> {
                val file = call.argument<String>("fileName") ?: ""
                val db = call.argument<Number>("clipDb")?.toDouble() ?: EchoDsp.SILENT_DB
                engine.setClipDb(file, db)
                result.success(null)
            }
            "stop" -> { engine.stop(); result.success(null) }
            "stopNow" -> { engine.stopNow("stopped-now"); result.success(null) }
            "state" -> result.success(state())
            else -> result.notImplemented()
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            val value = runCatching(work)
            main.post {
                value.fold({ result.success(it) }, { result.error("failed", it.javaClass.simpleName, null) })
            }
        }
    }

    private fun schedulePublish() {
        if (publishQueued) return
        publishQueued = true
        main.post { publishQueued = false; publish() }
    }

    private fun publish() {
        sink?.success(state())
    }

    private fun state(): Map<String, Any?> {
        val p = engine.playing
        return mapOf(
            "playing" to (p != null),
            "fileName" to p?.clip?.fileName,
            "name" to p?.clip?.name,
            "preview" to (p?.clip?.preview == true),
            "positionMs" to p?.positionMs,
            "durationMs" to p?.durationMs,
            "queued" to engine.queued.map { it.name },
            "route" to engine.route(),
            "headphones" to engine.headphonesConnected(),
            "lastStop" to engine.lastStop,
            "error" to engine.lastError,
        )
    }

    companion object {
        private const val METHODS = "velvet/echo"
        private const val STATE = "velvet/echo/state"

        @Volatile private var engine: EchoEngine? = null

        /** The process-wide engine, wired to Pineapples and diagnostics once. */
        fun shared(context: Context): EchoEngine = engine ?: synchronized(this) {
            engine ?: EchoEngine(context).also { e ->
                engine = e
                val core = VelvetCore.get(context)
                // Runs on the main thread at the front of its queue, the moment
                // Pineapples is pressed. No fade, queue cleared.
                core.addEmergencyListener { e.stopNow("pineapples") }
                core.addDiagnosticsProvider { e.diagnosticsSnapshot }
            }
        }
    }
}
