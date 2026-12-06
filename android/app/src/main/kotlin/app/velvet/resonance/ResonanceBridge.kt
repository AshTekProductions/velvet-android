package app.velvet.resonance

import android.content.ComponentName
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionToken
import app.velvet.resonance.dsp.AnalysisFrame
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Flutter ↔ Resonance. Commands go to the playback service through a Media3
 * MediaController; library work runs on one low-priority worker thread.
 * Independent of [app.velvet.PlatformBridge] and the device core.
 *
 * The visualiser feed runs only while Flutter listens, Velvet is visible and
 * music is playing, at about 30 updates a second.
 */
@UnstableApi
class ResonanceBridge(private val activity: FragmentActivity) {
    private val main = Handler(Looper.getMainLooper())
    private val library = ResonanceLibrary(activity)
    private val hub = AnalysisHub.shared
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "resonance-library").apply { isDaemon = true; priority = Thread.MIN_PRIORITY }
    }
    private val scanCancelled = AtomicBoolean(false)

    private var controllerFuture: ListenableFuture<MediaController>? = null
    private var controller: MediaController? = null
    private val waiting = mutableListOf<MethodChannel.Result>()
    private var stateSink: EventChannel.EventSink? = null
    private var scanSink: EventChannel.EventSink? = null
    private var visualSink: EventChannel.EventSink? = null
    private var visible = true
    private var queueVersion = 0
    private var sentQueueVersion = -1
    private val frame = AnalysisFrame()

    private var pendingFiles: MethodChannel.Result? = null
    private var pendingFolder: MethodChannel.Result? = null

    private val filesLauncher: ActivityResultLauncher<Array<String>> =
        activity.registerForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
            val result = pendingFiles ?: return@registerForActivityResult
            pendingFiles = null
            if (uris.isEmpty()) {
                result.success(emptyList<Any>())
                return@registerForActivityResult
            }
            worker.execute {
                val records = uris.map { uri ->
                    if (library.persist(uri)) library.describeFile(uri)
                    else mapOf("uri" to uri.toString(), "status" to "denied")
                }
                main.post { result.success(records) }
            }
        }

    private val folderLauncher: ActivityResultLauncher<Uri?> =
        activity.registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
            val result = pendingFolder ?: return@registerForActivityResult
            pendingFolder = null
            if (uri == null) {
                result.success(null)
                return@registerForActivityResult
            }
            worker.execute {
                val ok = library.persist(uri)
                val name = folderName(uri)
                main.post { result.success(if (ok) mapOf("uri" to uri.toString(), "name" to name) else null) }
            }
        }

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHODS).setMethodCallHandler(::onCall)
        EventChannel(messenger, STATE).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                stateSink = events
                sentQueueVersion = -1
                publish()
            }
            override fun onCancel(arguments: Any?) { stateSink = null }
        })
        EventChannel(messenger, SCAN).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) { scanSink = events }
            override fun onCancel(arguments: Any?) { scanSink = null }
        })
        EventChannel(messenger, VISUAL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                visualSink = events
                scheduleVisual()
            }
            override fun onCancel(arguments: Any?) {
                visualSink = null
                main.removeCallbacks(visualTick)
            }
        })
    }

    fun detach() {
        scanCancelled.set(true)
        main.removeCallbacks(visualTick)
        stateSink = null; scanSink = null; visualSink = null
        controllerFuture?.let { MediaController.releaseFuture(it) }
        controllerFuture = null
        controller = null
        worker.shutdown()
    }

    /** From MainActivity onStart/onStop: no visual updates while Velvet is hidden or the screen is off. */
    fun setVisible(isVisible: Boolean) {
        visible = isVisible
        if (isVisible) scheduleVisual() else main.removeCallbacks(visualTick)
    }

    // ---- Commands ----

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "connect" -> connect(result)
            "pickFiles" -> {
                if (pendingFiles != null) return result.error("busy", null, null)
                pendingFiles = result
                filesLauncher.launch(arrayOf("audio/*", "application/ogg"))
            }
            "pickFolder" -> {
                if (pendingFolder != null) return result.error("busy", null, null)
                pendingFolder = result
                folderLauncher.launch(null)
            }
            "scanFolder" -> scanFolder(call, result)
            "cancelScan" -> { scanCancelled.set(true); result.success(null) }
            "available" -> background(result) { library.available(call.argument<List<String>>("uris").orEmpty()) }
            "grants" -> background(result) { library.grants() }
            "release" -> background(result) { call.argument<String>("uri")?.let { library.release(Uri.parse(it)) }; null }
            "pruneArtwork" -> background(result) { library.pruneArtwork(call.argument<List<String>>("keep").orEmpty().toSet()); null }
            "artDirectory" -> result.success(ResonanceService.artDirectory(activity).absolutePath)
            "wipe" -> wipe(result)
            else -> playerCall(call, result)
        }
    }

    private fun playerCall(call: MethodCall, result: MethodChannel.Result) {
        val c = controller ?: return result.error("not-connected", "Resonance is not connected", null)
        when (call.method) {
            "setQueue" -> {
                val items = items(call)
                if (items.isEmpty()) {
                    c.clearMediaItems()
                } else {
                    val index = (call.argument<Int>("index") ?: 0).coerceIn(0, items.size - 1)
                    val position = (call.argument<Number>("positionMs") ?: 0).toLong()
                    c.setMediaItems(items, index, position)
                    c.prepare()
                    if (call.argument<Boolean>("play") == true) c.play()
                }
            }
            "addToQueue" -> {
                val items = items(call)
                if (call.argument<Boolean>("next") == true && c.mediaItemCount > 0) {
                    c.addMediaItems(c.currentMediaItemIndex + 1, items)
                } else {
                    c.addMediaItems(items)
                }
                if (c.playbackState == Player.STATE_IDLE) c.prepare()
            }
            "removeFromQueue" -> call.argument<Int>("index")?.takeIf { it in 0 until c.mediaItemCount }?.let(c::removeMediaItem)
            "moveInQueue" -> {
                val from = call.argument<Int>("from") ?: -1
                val to = call.argument<Int>("to") ?: -1
                if (from in 0 until c.mediaItemCount && to in 0 until c.mediaItemCount) c.moveMediaItem(from, to)
            }
            "play" -> {
                if (c.playbackState == Player.STATE_IDLE) c.prepare()
                if (c.playbackState == Player.STATE_ENDED) c.seekToDefaultPosition()
                c.play()
            }
            "pause" -> c.pause()
            "next" -> c.seekToNext()
            "previous" -> c.seekToPrevious()
            "seek" -> c.seekTo((call.argument<Number>("positionMs") ?: 0).toLong().coerceAtLeast(0))
            "seekToIndex" -> call.argument<Int>("index")?.takeIf { it in 0 until c.mediaItemCount }?.let { c.seekToDefaultPosition(it) }
            "setShuffle" -> c.shuffleModeEnabled = call.argument<Boolean>("enabled") == true
            "setRepeat" -> c.repeatMode = (call.argument<Int>("mode") ?: 0).coerceIn(0, 2)
            "setAudio" -> {
                val args = Bundle()
                call.argument<Number>("volume")?.let { args.putFloat(ResonanceService.EXTRA_VOLUME, it.toFloat()) }
                call.argument<Boolean>("muted")?.let { args.putBoolean(ResonanceService.EXTRA_MUTED, it) }
                call.argument<Number>("sensitivity")?.let { args.putFloat(ResonanceService.EXTRA_SENSITIVITY, it.toFloat()) }
                call.argument<List<Number>>("eqGains")?.let { gains ->
                    args.putFloatArray(ResonanceService.EXTRA_EQ_GAINS, gains.map { it.toFloat() }.toFloatArray())
                    args.putBoolean(ResonanceService.EXTRA_EQ_ENABLED, call.argument<Boolean>("eqEnabled") == true)
                }
                c.sendCustomCommand(SessionCommand(ResonanceService.CMD_AUDIO, Bundle.EMPTY), args)
            }
            "state" -> return result.success(snapshot(includeQueue = true))
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun items(call: MethodCall): List<MediaItem> =
        call.argument<List<Map<*, *>>>("items").orEmpty().mapNotNull(QueueItem::fromMap).map(ResonanceService::toMediaItem)

    private fun connect(result: MethodChannel.Result) {
        if (controller != null) return result.success(true)
        waiting += result
        if (controllerFuture != null) return
        val token = SessionToken(activity, ComponentName(activity, ResonanceService::class.java))
        val future = MediaController.Builder(activity, token)
            .setListener(object : MediaController.Listener {
                override fun onExtrasChanged(controller: MediaController, extras: Bundle) = publish()
            })
            .buildAsync()
        controllerFuture = future
        future.addListener({
            val c = runCatching { future.get() }.getOrNull()
            controller = c
            c?.addListener(object : Player.Listener {
                override fun onEvents(player: Player, events: Player.Events) {
                    if (events.contains(Player.EVENT_TIMELINE_CHANGED)) queueVersion++
                    if (events.contains(Player.EVENT_IS_PLAYING_CHANGED)) scheduleVisual()
                    publish()
                }
            })
            val ok = c != null
            waiting.forEach { it.success(ok) }
            waiting.clear()
            if (!ok) controllerFuture = null
            publish()
        }, ContextCompat.getMainExecutor(activity))
    }

    private fun scanFolder(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")?.let(Uri::parse) ?: return result.error("bad-args", null, null)
        @Suppress("UNCHECKED_CAST")
        val known = (call.argument<Map<String, List<Number>>>("known") ?: emptyMap())
            .mapValues { (_, v) -> (v.getOrNull(0)?.toLong() ?: -1L) to (v.getOrNull(1)?.toLong() ?: 0L) }
        scanCancelled.set(false)
        worker.execute {
            val batch = ArrayList<Map<String, Any?>>(BATCH)
            var sent = 0
            fun flush() {
                if (batch.isEmpty()) return
                val copy = ArrayList(batch)
                batch.clear()
                sent += copy.size
                val count = sent
                main.post { scanSink?.success(mapOf("folder" to uri.toString(), "tracks" to copy, "scanned" to count)) }
            }
            val summary = try {
                library.scanTree(uri, known, scanCancelled::get) { record ->
                    batch += record
                    if (batch.size >= BATCH) flush()
                }
            } catch (e: Exception) {
                main.post { result.error("scan-failed", e.javaClass.simpleName, null) }
                return@execute
            }
            flush()
            main.post {
                result.success(mapOf("found" to summary.found, "unreadable" to summary.unreadable, "cancelled" to summary.cancelled))
            }
        }
    }

    private fun wipe(result: MethodChannel.Result) {
        scanCancelled.set(true)
        controller?.sendCustomCommand(SessionCommand(ResonanceService.CMD_CLEAR, Bundle.EMPTY), Bundle.EMPTY)
        worker.execute {
            library.releaseAll()
            library.clearArtwork()
            ResumeStore(ResonanceService.directory(activity)).destroy()
            main.post { result.success(null) }
        }
    }

    private fun <T> background(result: MethodChannel.Result, body: () -> T) {
        worker.execute {
            val value = runCatching(body)
            main.post {
                value.fold({ result.success(it) }, { result.error("failed", it.javaClass.simpleName, null) })
            }
        }
    }

    private fun folderName(tree: Uri): String = try {
        val doc = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        activity.contentResolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Music folder"
    } catch (_: Exception) {
        "Music folder"
    }

    // ---- State ----

    private fun publish() {
        val sink = stateSink ?: return
        sink.success(snapshot(includeQueue = sentQueueVersion != queueVersion))
        // Only a connected snapshot carries the queue. Marking it sent before
        // the controller connected lost the queue after Velvet was reopened
        // (found on the emulator: the mini-player vanished while music played).
        if (controller != null) sentQueueVersion = queueVersion
    }

    private fun snapshot(includeQueue: Boolean): Map<String, Any?> {
        val c = controller ?: return mapOf("connected" to false)
        val extras = c.sessionExtras
        val map = mutableMapOf<String, Any?>(
            "connected" to true,
            "playing" to c.isPlaying,
            "playWhenReady" to c.playWhenReady,
            "playbackState" to c.playbackState,
            "mediaId" to c.currentMediaItem?.mediaId,
            "index" to c.currentMediaItemIndex,
            "positionMs" to c.currentPosition.coerceAtLeast(0),
            "durationMs" to c.duration.takeIf { it != C.TIME_UNSET },
            "shuffle" to c.shuffleModeEnabled,
            "repeat" to c.repeatMode,
            "count" to c.mediaItemCount,
            "volume" to extras.getFloat(ResonanceService.EXTRA_VOLUME, 1f).toDouble(),
            "muted" to extras.getBoolean(ResonanceService.EXTRA_MUTED, false),
            "eqEnabled" to extras.getBoolean(ResonanceService.EXTRA_EQ_ENABLED, false),
            "eqGains" to extras.getFloatArray(ResonanceService.EXTRA_EQ_GAINS)?.map { it.toDouble() },
            "sensitivity" to extras.getFloat(ResonanceService.EXTRA_SENSITIVITY, 1f).toDouble(),
            "problemId" to extras.getString(ResonanceService.EXTRA_PROBLEM_ID),
            "problemCode" to extras.getInt(ResonanceService.EXTRA_PROBLEM_CODE, 0),
            "problemSeq" to extras.getInt(ResonanceService.EXTRA_PROBLEM_SEQ, 0),
            "error" to c.playerError?.errorCodeName,
        )
        if (includeQueue) {
            map["queue"] = (0 until c.mediaItemCount).map { c.getMediaItemAt(it).mediaId }
            map["order"] = playbackOrder(c)
        }
        return map
    }

    /** Queue indices in the order they will play (differs from the list when shuffled). */
    private fun playbackOrder(c: MediaController): List<Int> {
        val t: Timeline = c.currentTimeline
        if (t.isEmpty) return emptyList()
        val order = ArrayList<Int>(t.windowCount)
        var i = t.getFirstWindowIndex(c.shuffleModeEnabled)
        while (i != C.INDEX_UNSET && order.size < t.windowCount) {
            order += i
            i = t.getNextWindowIndex(i, Player.REPEAT_MODE_OFF, c.shuffleModeEnabled)
        }
        return order
    }

    // ---- Visualiser feed ----

    private val visualTick = object : Runnable {
        override fun run() {
            val sink = visualSink ?: return
            val c = controller ?: return
            if (!visible || !c.isPlaying) return
            val id = c.currentMediaItem?.mediaId
            if (id != null && hub.frameAt(id, c.currentPosition * 1000, frame)) sink.success(frameMap(frame))
            main.postDelayed(this, VISUAL_INTERVAL_MS)
        }
    }

    private fun scheduleVisual() {
        main.removeCallbacks(visualTick)
        if (visualSink != null && visible && controller?.isPlaying == true) main.post(visualTick)
    }

    private fun frameMap(f: AnalysisFrame): Map<String, Any?> = mapOf(
        "mediaId" to f.mediaId,
        "positionMs" to f.positionUs / 1000,
        "levelDb" to f.levelDb.toDouble(),
        "longTermDb" to f.longTermDb.toDouble(),
        "crestDb" to f.crestDb.toDouble(),
        "dynamicRangeDb" to f.dynamicRangeDb.toDouble(),
        "levelChangeDb" to f.levelChangeDb.toDouble(),
        "suddenChange" to f.suddenChange,
        "quiet" to f.quiet,
        "bass" to f.bass.toDouble(),
        "mid" to f.mid.toDouble(),
        "treble" to f.treble.toDouble(),
        "spectrum" to f.spectrum.copyOf(),
        "waveform" to f.waveform.copyOf(),
        "centroidHz" to f.centroidHz.toDouble(),
        "flatness" to f.flatness.toDouble(),
        "spectralChange" to f.spectralChange.toDouble(),
        "percussiveness" to f.percussiveness.toDouble(),
        "sustained" to f.sustained.toDouble(),
        "vocalRange" to f.vocalRange.toDouble(),
        "onset" to f.onset,
        "kick" to f.kick.toDouble(),
        "kickOnset" to f.kickOnset,
        "snare" to f.snare.toDouble(),
        "snareOnset" to f.snareOnset,
        "cymbal" to f.cymbal.toDouble(),
        "cymbalOnset" to f.cymbalOnset,
        "highActivity" to f.highActivity.toDouble(),
        "tempoBpm" to f.tempoBpm.toDouble(),
        "tempoConfidence" to f.tempoConfidence.toDouble(),
        "tempoChanged" to f.tempoChanged,
    )

    companion object {
        const val METHODS = "velvet/resonance"
        const val STATE = "velvet/resonance/state"
        const val SCAN = "velvet/resonance/scan"
        const val VISUAL = "velvet/resonance/visual"
        private const val BATCH = 100
        private const val VISUAL_INTERVAL_MS = 33L
    }
}
