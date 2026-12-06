package app.velvet.resonance

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.core.net.toUri
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionError
import androidx.media3.session.SessionResult
import app.velvet.MainActivity
import app.velvet.R
import app.velvet.resonance.dsp.Equaliser
import app.velvet.resonance.dsp.EqualiserSettings
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import java.io.File

/**
 * Resonance's playback service: one ExoPlayer inside a Media3 MediaSession,
 * which provides background playback, the media notification, lock-screen
 * and Bluetooth headset controls, and audio focus.
 *
 * It is entirely separate from Velvet's device core: it never calls
 * VelvetCore, shares no thread with it (playback runs on ExoPlayer's own
 * thread, analysis inside the audio sink) and nothing here can start, resume
 * or delay a device session or a stop.
 *
 * Only Velvet itself and trusted system controllers (notification, lock
 * screen, Bluetooth) may connect; other apps are refused. Only Velvet can
 * load tracks, and only content:// URIs.
 */
@UnstableApi
class ResonanceService : MediaSessionService() {
    private var session: MediaSession? = null
    private var player: ExoPlayer? = null
    private lateinit var store: ResumeStore
    private lateinit var artwork: LocalArtworkLoader
    private val hub = AnalysisHub.shared
    private val main = Handler(Looper.getMainLooper())

    private var volume = 1f
    private var muted = false
    private var consecutiveErrors = 0
    private var problemSeq = 0
    private var lastProblem: Pair<String, Int>? = null

    private val periodicSave = object : Runnable {
        override fun run() {
            save()
            if (player?.isPlaying == true) main.postDelayed(this, SAVE_INTERVAL_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        val dir = directory(this)
        store = ResumeStore(dir)
        artwork = LocalArtworkLoader(artDirectory(this))
        val p = ResonancePlayerFactory.build(this)
        player = p
        p.addListener(PlayerEvents())
        val activity = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        session = MediaSession.Builder(this, p)
            .setId(SESSION_ID)
            .setSessionActivity(activity)
            .setBitmapLoader(artwork)
            .setCallback(Callback())
            .build()
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider.Builder(this)
                .setChannelId(CHANNEL_ID)
                .setChannelName(R.string.channel_music)
                .build()
                .apply { setSmallIcon(R.drawable.ic_stat_velvet) },
        )
        restore(p)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        save()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        main.removeCallbacks(periodicSave)
        save()
        session?.run {
            player.release()
            release()
        }
        session = null
        player = null
        artwork.shutdown()
        hub.discardExcept(null)
        MusicClock.shared.publish(null, 0, playing = false, speed = 1f)
        super.onDestroy()
    }

    // ---- State ----

    private fun restore(p: ExoPlayer) {
        val state = store.read() ?: return
        volume = state.volume
        muted = state.muted
        hub.setEqualiser(state.equaliser)
        hub.sensitivity = state.sensitivity
        applyVolume()
        if (state.queue.isEmpty()) return
        p.setMediaItems(state.queue.map(::toMediaItem), state.index, state.positionMs)
        p.shuffleModeEnabled = state.shuffle
        p.repeatMode = state.repeatMode
        p.prepare()
        publishExtras()
    }

    private fun save() {
        val p = player ?: return
        val queue = (0 until p.mediaItemCount).mapNotNull { fromMediaItem(p.getMediaItemAt(it)) }
        store.write(
            ResumeState(
                queue = queue.take(ResumeState.MAX_QUEUE),
                index = p.currentMediaItemIndex.coerceAtLeast(0),
                positionMs = p.currentPosition.coerceAtLeast(0),
                shuffle = p.shuffleModeEnabled,
                repeatMode = p.repeatMode,
                volume = volume,
                muted = muted,
                equaliser = hub.equaliser,
                sensitivity = hub.sensitivity,
            ),
        )
    }

    /** Silent Resonance is the player's own volume: the phone's media volume is never changed. */
    private fun applyVolume() {
        player?.volume = if (muted) 0f else volume
    }

    private fun publishExtras() {
        val s = session ?: return
        s.setSessionExtras(
            Bundle().apply {
                putFloat(EXTRA_VOLUME, volume)
                putBoolean(EXTRA_MUTED, muted)
                putBoolean(EXTRA_EQ_ENABLED, hub.equaliser.enabled)
                putFloatArray(EXTRA_EQ_GAINS, hub.equaliser.gainsDb.toFloatArray())
                putFloat(EXTRA_SENSITIVITY, hub.sensitivity)
                lastProblem?.let { (id, code) ->
                    putString(EXTRA_PROBLEM_ID, id)
                    putInt(EXTRA_PROBLEM_CODE, code)
                    putInt(EXTRA_PROBLEM_SEQ, problemSeq)
                }
            },
        )
    }

    private fun updateUpcoming() {
        val p = player ?: return
        val next = p.nextMediaItemIndex
        hub.upcoming = if (next == C.INDEX_UNSET) {
            null
        } else {
            val item = p.getMediaItemAt(next)
            val durationMs = item.mediaMetadata.durationMs
            AnalysisHub.Upcoming(item.mediaId, if (durationMs != null && durationMs > 0) durationMs * 1000 else C.TIME_UNSET)
        }
    }

    private inner class PlayerEvents : Player.Listener {
        /** After every batch of changes: tell off-main-thread consumers where playback is. */
        override fun onEvents(player: Player, events: Player.Events) {
            MusicClock.shared.publish(
                player.currentMediaItem?.mediaId,
                player.currentPosition,
                player.isPlaying,
                player.playbackParameters.speed,
            )
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            main.removeCallbacks(periodicSave)
            if (isPlaying) {
                consecutiveErrors = 0
                main.postDelayed(periodicSave, SAVE_INTERVAL_MS)
            } else {
                save()
            }
        }

        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            // The previous item's analysis is obsolete once its successor plays.
            hub.discardExcept(mediaItem?.mediaId)
            updateUpcoming()
            save()
        }

        override fun onTimelineChanged(timeline: androidx.media3.common.Timeline, reason: Int) {
            updateUpcoming()
            if (reason == Player.TIMELINE_CHANGE_REASON_PLAYLIST_CHANGED) save()
        }

        override fun onShuffleModeEnabledChanged(shuffleModeEnabled: Boolean) {
            updateUpcoming()
            save()
        }

        override fun onRepeatModeChanged(repeatMode: Int) {
            updateUpcoming()
            save()
        }

        override fun onPlayerError(error: PlaybackException) {
            val p = player ?: return
            val id = p.currentMediaItem?.mediaId ?: return
            problemSeq++
            lastProblem = id to error.errorCode
            publishExtras()
            consecutiveErrors++
            // Skip a missing, unreadable or corrupt file instead of stopping,
            // but never loop over a queue in which nothing can be played.
            if (consecutiveErrors < p.mediaItemCount && p.hasNextMediaItem()) {
                p.seekToNextMediaItem()
                p.prepare()
            }
        }
    }

    // ---- Controllers ----

    private inner class Callback : MediaSession.Callback {
        override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult {
            val own = controller.packageName == packageName
            if (!own && !controller.isTrusted && !session.isMediaNotificationController(controller)) {
                return MediaSession.ConnectionResult.reject()
            }
            val builder = MediaSession.ConnectionResult.AcceptedResultBuilder(session)
            if (own) {
                builder.setAvailableSessionCommands(
                    MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS.buildUpon()
                        .add(SessionCommand(CMD_AUDIO, Bundle.EMPTY))
                        .add(SessionCommand(CMD_CLEAR, Bundle.EMPTY))
                        .build(),
                )
            }
            return builder.build()
        }

        override fun onPostConnect(session: MediaSession, controller: MediaSession.ControllerInfo) {
            publishExtras()
        }

        override fun onAddMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: List<MediaItem>,
        ): ListenableFuture<List<MediaItem>> {
            if (controller.packageName != packageName) {
                return Futures.immediateFailedFuture(UnsupportedOperationException("Only Velvet can add tracks"))
            }
            val resolved = mediaItems.map { item ->
                val uri = item.requestMetadata.mediaUri
                if (uri == null || uri.scheme != "content") {
                    return Futures.immediateFailedFuture(IllegalArgumentException("content URIs only"))
                }
                item.buildUpon().setUri(uri).build()
            }
            return Futures.immediateFuture(resolved)
        }

        override fun onCustomCommand(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            customCommand: SessionCommand,
            args: Bundle,
        ): ListenableFuture<SessionResult> {
            if (controller.packageName != packageName) {
                return Futures.immediateFuture(SessionResult(SessionError.ERROR_PERMISSION_DENIED))
            }
            when (customCommand.customAction) {
                CMD_AUDIO -> {
                    if (args.containsKey(EXTRA_VOLUME)) volume = args.getFloat(EXTRA_VOLUME).coerceIn(0f, 1f)
                    if (args.containsKey(EXTRA_MUTED)) muted = args.getBoolean(EXTRA_MUTED)
                    if (args.containsKey(EXTRA_SENSITIVITY)) hub.sensitivity = args.getFloat(EXTRA_SENSITIVITY).coerceIn(0.5f, 2f)
                    val gains = args.getFloatArray(EXTRA_EQ_GAINS)
                    if (gains != null && gains.size == Equaliser.BANDS) {
                        hub.setEqualiser(EqualiserSettings(args.getBoolean(EXTRA_EQ_ENABLED), gains.toList()))
                    }
                    applyVolume()
                    publishExtras()
                    save()
                }
                CMD_CLEAR -> {
                    player?.run {
                        stop()
                        clearMediaItems()
                    }
                    lastProblem = null
                    store.destroy()
                    hub.discardExcept(null)
                }
                else -> return Futures.immediateFuture(SessionResult(SessionError.ERROR_NOT_SUPPORTED))
            }
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }
    }

    companion object {
        const val SESSION_ID = "velvet-resonance"
        const val CHANNEL_ID = "resonance_playback"
        const val CMD_AUDIO = "app.velvet.resonance.AUDIO"
        const val CMD_CLEAR = "app.velvet.resonance.CLEAR"
        const val EXTRA_VOLUME = "volume"
        const val EXTRA_MUTED = "muted"
        const val EXTRA_EQ_ENABLED = "eqEnabled"
        const val EXTRA_EQ_GAINS = "eqGains"
        const val EXTRA_SENSITIVITY = "sensitivity"
        const val EXTRA_PROBLEM_ID = "problemId"
        const val EXTRA_PROBLEM_CODE = "problemCode"
        const val EXTRA_PROBLEM_SEQ = "problemSeq"
        private const val SAVE_INTERVAL_MS = 15_000L

        fun directory(context: Context): File = File(context.noBackupFilesDir, "resonance").apply { mkdirs() }
        fun artDirectory(context: Context): File = File(directory(context), "art").apply { mkdirs() }

        fun toMediaItem(q: QueueItem): MediaItem {
            val uri = Uri.parse(q.uri)
            return MediaItem.Builder()
                .setMediaId(q.id)
                .setUri(uri)
                .setRequestMetadata(MediaItem.RequestMetadata.Builder().setMediaUri(uri).build())
                .setMediaMetadata(
                    MediaMetadata.Builder()
                        .setTitle(q.title)
                        .setArtist(q.artist)
                        .setAlbumTitle(q.album)
                        .setDurationMs(q.durationMs)
                        .setArtworkUri(q.artPath?.let { File(it).toUri() })
                        .setIsPlayable(true)
                        .setIsBrowsable(false)
                        .build(),
                )
                .build()
        }

        fun fromMediaItem(item: MediaItem): QueueItem? {
            val uri = item.localConfiguration?.uri ?: item.requestMetadata.mediaUri ?: return null
            val m = item.mediaMetadata
            return QueueItem(
                id = item.mediaId,
                uri = uri.toString(),
                title = m.title?.toString() ?: "Untitled",
                artist = m.artist?.toString(),
                album = m.albumTitle?.toString(),
                artPath = m.artworkUri?.path,
                durationMs = m.durationMs,
            )
        }
    }
}
