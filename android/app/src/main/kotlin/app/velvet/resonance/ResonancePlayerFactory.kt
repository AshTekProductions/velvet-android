package app.velvet.resonance

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.ContentDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.RenderersFactory
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.metadata.MetadataOutput
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.text.TextOutput
import androidx.media3.exoplayer.video.VideoRendererEventListener
import androidx.media3.extractor.DefaultExtractorsFactory
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Builds Resonance's single ExoPlayer: audio renderer only, decoding through
 * Android's MediaCodec (hardware where the phone has it), the
 * [ResonanceProcessor] in the sink, content:// sources only.
 */
@UnstableApi
object ResonancePlayerFactory {
    fun build(context: Context): ExoPlayer {
        val app = context.applicationContext
        val renderers = RenderersFactory { handler: Handler, _: VideoRendererEventListener, audio: AudioRendererEventListener, _: TextOutput, _: MetadataOutput ->
            val sink = DefaultAudioSink.Builder(app)
                .setAudioProcessors(arrayOf(ResonanceProcessor()))
                .setEnableFloatOutput(false)
                .build()
            arrayOf<Renderer>(MediaCodecAudioRenderer(app, MediaCodecSelector.DEFAULT, true, handler, audio, sink))
        }
        val extractors = DefaultExtractorsFactory().setConstantBitrateSeekingEnabled(true)
        val sources = ProgressiveMediaSource.Factory({ ContentOnlyDataSource(app) }, extractors)
        return ExoPlayer.Builder(app, renderers, sources)
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(),
                /* handleAudioFocus= */ true,
            )
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()
    }
}

/**
 * Reads only content:// URIs the person granted through the Storage Access
 * Framework. There is no network path: anything else is refused before any
 * I/O.
 */
@UnstableApi
class ContentOnlyDataSource(context: Context, private val delegate: ContentDataSource = ContentDataSource(context)) : DataSource by delegate {
    override fun open(dataSpec: DataSpec): Long {
        if (dataSpec.uri.scheme != "content") throw IOException("Resonance plays local files only")
        return delegate.open(dataSpec)
    }
}

/**
 * Artwork for the notification and lock screen, from Resonance's own
 * artwork cache only. Never fetches a URI from anywhere else.
 */
@UnstableApi
class LocalArtworkLoader(private val artDir: File) : BitmapLoader {
    private val executor = MoreExecutors.listeningDecorator(
        Executors.newSingleThreadExecutor { r -> Thread(r, "resonance-art").apply { isDaemon = true; priority = Thread.MIN_PRIORITY } },
    )

    override fun supportsMimeType(mimeType: String): Boolean = mimeType == "image/jpeg" || mimeType == "image/png"

    override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> = executor.submit<Bitmap> {
        BitmapFactory.decodeByteArray(data, 0, data.size) ?: throw IOException("not an image")
    }

    override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> {
        val path = uri.path
        if (uri.scheme != "file" || path == null) return Futures.immediateFailedFuture(IOException("local artwork only"))
        val file = File(path).canonicalFile
        if (file.parentFile != artDir.canonicalFile) return Futures.immediateFailedFuture(IOException("outside artwork cache"))
        return executor.submit<Bitmap> { BitmapFactory.decodeFile(file.path) ?: throw IOException("unreadable artwork") }
    }

    fun shutdown() = executor.shutdown()
}
