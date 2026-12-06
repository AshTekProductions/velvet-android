package app.velvet.echo

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.FileDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.RenderersFactory
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.extractor.DefaultExtractorsFactory
import java.io.File
import java.io.IOException

/**
 * Echo playback: one clip at a time from a native queue, only when the person
 * asks, always visible in the app.
 *
 * - Its own ExoPlayer and [EchoProcessor]; no audio focus, so it never pauses
 *   or ducks Resonance, and Silent Resonance never mutes it.
 * - Pineapples ([stopNow]) silences the processor, stops the player (which
 *   flushes the audio track) and clears the queue, with no fade.
 * - Headphones unplugged / Bluetooth audio lost: stops at once and clears the
 *   queue; never continues on the speaker. With "headphones only", it refuses
 *   to start without headphones and stops if they go.
 * - A phone call (audio mode not normal) stops it and refuses new clips.
 *
 * Main thread only.
 */
@UnstableApi
class EchoEngine(context: Context) {
    private val context: Context = context.applicationContext
    var onChange: () -> Unit = {}

    /** Read from the core thread by diagnostics; refreshed on every change. */
    @Volatile var diagnosticsSnapshot: Map<String, Any?> = emptyMap()
        private set

    private fun changed() {
        diagnosticsSnapshot = diagnostics()
        onChange()
    }
    private val main = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(AudioManager::class.java)
    private val processor = EchoProcessor()
    private var player: ExoPlayer? = null
    private val queue = ArrayDeque<EchoClip>()
    private var current: EchoClip? = null
    private var mix = EchoMix()
    private var stopping = false
    private var receiverRegistered = false

    var lastStop: String? = null
        private set
    var lastError: String? = null
        private set
    var lastStopAtMs: Long = 0
        private set
    var clipsPlayed = 0
        private set

    val playing: Clip? get() = current?.let { Clip(it, positionMs(), durationMs()) }
    val queued: List<EchoClip> get() = queue.toList()

    data class Clip(val clip: EchoClip, val positionMs: Long, val durationMs: Long?)

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) stopNow("headphones-disconnected")
        }
    }

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
            if (current != null && mix.headphonesOnly && !headphonesConnected()) stopNow("headphones-disconnected")
            changed()
        }
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = changed()
    }

    private val tick = object : Runnable {
        override fun run() {
            if (current == null) return
            if (audio.mode != AudioManager.MODE_NORMAL) return stopNow("call")
            changed()
            main.postDelayed(this, TICK_MS)
        }
    }

    init {
        audio.registerAudioDeviceCallback(devices, main)
    }

    fun setMix(newMix: EchoMix) {
        mix = newMix
        processor.limiter = mix.limiter
        processor.fadeInMs = mix.fadeInMs
        current?.let { processor.gainDb = mix.gainDb(it.clipDb, it.preview) }
        if (current != null && mix.headphonesOnly && !headphonesConnected()) stopNow("headphones-disconnected")
        changed()
    }

    /** Volume change for the clip that is playing (smoothed by the DSP). */
    fun setClipDb(fileName: String, clipDb: Double) {
        current?.takeIf { it.fileName == fileName }?.let {
            current = it.copy(clipDb = clipDb.coerceAtMost(EchoDsp.MAX_GAIN_DB))
            processor.gainDb = mix.gainDb(current!!.clipDb, it.preview)
        }
        for (i in queue.indices) if (queue[i].fileName == fileName) queue[i] = queue[i].copy(clipDb = clipDb)
    }

    /**
     * Plays [clips] now (replacing anything playing, after its fade) or adds
     * them to the queue. Returns null, or why it refused.
     */
    fun play(clips: List<EchoClip>, enqueue: Boolean): String? {
        if (clips.isEmpty()) return null
        refusal()?.let { return it }
        if (clips.any { !file(it.fileName).isFile }) return "missing"
        if (enqueue && current != null) {
            if (queue.size + clips.size > MAX_QUEUE) return "queue-full"
            queue.addAll(clips)
            changed()
            return null
        }
        queue.clear()
        queue.addAll(clips.drop(1))
        startClip(clips.first())
        return null
    }

    fun refusal(): String? = when {
        audio.mode != AudioManager.MODE_NORMAL -> "call"
        mix.headphonesOnly && !headphonesConnected() -> "no-headphones"
        else -> null
    }

    /** The person's Stop: gentle fade, then the queue is cleared. */
    fun stop() {
        queue.clear()
        val c = current ?: return changed()
        if (stopping) return
        stopping = true
        processor.fadeOut(mix.fadeOutMs)
        main.postDelayed({ if (current === c) finish("stopped") }, mix.fadeOutMs + FADE_TAIL_MS)
        changed()
    }

    /** Pineapples, disconnects, calls, errors: immediate, no fade. Idempotent. */
    fun stopNow(reason: String) {
        val had = current != null || queue.isNotEmpty()
        queue.clear()
        processor.silenceNow()
        player?.let {
            it.volume = 0f
            it.stop()
            it.clearMediaItems()
        }
        if (had) finish(reason, advance = false) else changed()
    }

    fun release() {
        stopNow("closed")
        main.removeCallbacks(tick)
        runCatching { audio.unregisterAudioDeviceCallback(devices) }
        unregisterNoisy()
        player?.release()
        player = null
    }

    fun headphonesConnected(): Boolean =
        audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in HEADPHONE_TYPES }

    fun route(): String {
        val outputs = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }
        return when {
            outputs.any { it in BLUETOOTH_TYPES } -> "bluetooth-headphones"
            outputs.any { it in HEADPHONE_TYPES } -> "wired-headphones"
            else -> "speaker"
        }
    }

    private fun startClip(clip: EchoClip) {
        stopping = false
        current = clip
        clipsPlayed++
        lastError = null
        val p = player ?: build().also { player = it }
        processor.gainDb = mix.gainDb(clip.clipDb, clip.preview)
        processor.limiter = mix.limiter
        processor.fadeInMs = mix.fadeInMs
        val clipping = MediaItem.ClippingConfiguration.Builder()
            .setStartPositionMs(clip.startMs)
            .apply { clip.endMs?.let { setEndPositionMs(it) } }
            .build()
        p.setMediaItem(MediaItem.Builder().setUri(Uri.fromFile(file(clip.fileName))).setClippingConfiguration(clipping).build())
        p.volume = 1f
        p.prepare()
        p.play()
        registerNoisy()
        main.removeCallbacks(tick)
        main.post(tick)
        changed()
    }

    private fun finish(reason: String, advance: Boolean = true) {
        current = null
        stopping = false
        lastStop = reason
        lastStopAtMs = SystemClock.elapsedRealtime()
        main.removeCallbacks(tick)
        val next = if (advance && reason == "ended") queue.removeFirstOrNull() else null
        if (next != null && refusal() == null) {
            main.postDelayed({ if (current == null) startClip(next) }, GAP_MS)
            current = null
        } else {
            if (next != null) { queue.clear(); lastStop = refusal() }
            player?.let { it.stop(); it.clearMediaItems() }
            unregisterNoisy()
        }
        changed()
    }

    private fun build(): ExoPlayer {
        val app = context.applicationContext
        val renderers = RenderersFactory { handler: android.os.Handler, _: androidx.media3.exoplayer.video.VideoRendererEventListener, audioListener: androidx.media3.exoplayer.audio.AudioRendererEventListener, _: androidx.media3.exoplayer.text.TextOutput, _: androidx.media3.exoplayer.metadata.MetadataOutput ->
            val sink = DefaultAudioSink.Builder(app)
                .setAudioProcessors(arrayOf(processor))
                .setEnableFloatOutput(false)
                .build()
            arrayOf<Renderer>(MediaCodecAudioRenderer(app, MediaCodecSelector.DEFAULT, handler, audioListener, sink))
        }
        val dir = EchoImporter.directory(app).canonicalFile
        val sources = ProgressiveMediaSource.Factory({ EchoFileDataSource(dir) }, DefaultExtractorsFactory())
        return ExoPlayer.Builder(app, renderers, sources)
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_SPEECH).build(),
                /* handleAudioFocus= */ false,
            )
            .setHandleAudioBecomingNoisy(false)
            .setWakeMode(C.WAKE_MODE_NONE)
            .build()
            .also { p ->
                p.addListener(object : Player.Listener {
                    override fun onPlaybackStateChanged(state: Int) {
                        if (state == Player.STATE_ENDED && current != null && !stopping) finish("ended")
                    }
                    override fun onPlayerError(error: PlaybackException) {
                        lastError = error.errorCodeName
                        stopNow("error")
                    }
                })
            }
    }

    private fun positionMs(): Long = player?.currentPosition ?: 0

    private fun durationMs(): Long? = player?.duration?.takeIf { it != C.TIME_UNSET }

    private fun file(name: String) = File(EchoImporter.directory(context), name)

    private fun registerNoisy() {
        if (receiverRegistered) return
        ContextCompat.registerReceiver(context, noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED)
        receiverRegistered = true
    }

    private fun unregisterNoisy() {
        if (!receiverRegistered) return
        runCatching { context.unregisterReceiver(noisy) }
        receiverRegistered = false
    }

    fun diagnostics(): Map<String, Any?> = mapOf(
        "section" to "echo",
        "playing" to (current != null),
        "previewing" to (current?.preview == true),
        "queued" to queue.size,
        "clipsPlayed" to clipsPlayed,
        "lastStop" to lastStop,
        "lastStopAgoMs" to if (lastStopAtMs == 0L) null else SystemClock.elapsedRealtime() - lastStopAtMs,
        "lastError" to lastError,
        "route" to route(),
        "headphones" to headphonesConnected(),
        "headphonesOnly" to mix.headphonesOnly,
        "audioMode" to audio.mode,
        "muted" to mix.muted,
        "masterDb" to mix.masterDb,
        "maxDb" to mix.maxDb,
        "targetGainDb" to (current?.let { mix.gainDb(it.clipDb, it.preview) }),
        // The processor only updates while audio flows; once stopped nothing plays.
        "appliedGain" to (if (current == null) 0.0 else processor.appliedGain),
        "limiter" to mix.limiter,
        "audioFocus" to "none (never pauses or ducks music)",
    )

    companion object {
        const val MAX_QUEUE = 20
        private const val TICK_MS = 250L
        private const val GAP_MS = 400L
        private const val FADE_TAIL_MS = 80L
        private val BLUETOOTH_TYPES = setOf(
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_HEARING_AID,
        )
        private val HEADPHONE_TYPES = BLUETOOTH_TYPES + setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_USB_HEADSET,
        )
    }
}

/** Plays only files inside Echo's private directory. */
@UnstableApi
class EchoFileDataSource(private val dir: File, private val delegate: FileDataSource = FileDataSource()) : DataSource by delegate {
    override fun open(dataSpec: DataSpec): Long {
        val path = dataSpec.uri.path
        if (dataSpec.uri.scheme != "file" || path == null) throw IOException("Echo plays its own recordings only")
        if (File(path).canonicalFile.parentFile != dir) throw IOException("outside Echo's storage")
        return delegate.open(dataSpec)
    }
}
