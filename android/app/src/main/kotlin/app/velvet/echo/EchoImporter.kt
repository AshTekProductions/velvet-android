package app.velvet.echo

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File
import java.io.IOException
import java.nio.ByteOrder
import java.util.UUID

/**
 * Imports a recording the person picked: copies it into Velvet's private
 * storage (never backed up by Android, deleted by Wipe All Data), checks
 * that Android can decode it, and measures its peak and loudness once so
 * playback can normalise it. The original file is never changed or kept
 * open. No microphone, no network.
 */
class EchoImporter(private val context: Context) {
    val directory: File get() = directory(context)

    class ImportException(val code: String) : IOException(code)

    /** Runs on a worker thread. */
    fun import(uri: Uri): Map<String, Any?> {
        if (uri.scheme != "content") throw ImportException("unsupported")
        val resolver = context.contentResolver
        val displayName = displayName(uri)
        val ext = extensionOf(displayName, resolver.getType(uri))
        val name = "${UUID.randomUUID().toString().replace("-", "")}.$ext"
        val dir = directory.apply { mkdirs() }
        val target = File(dir, name)
        try {
            resolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { out ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        total += n
                        if (total > MAX_BYTES) throw ImportException("too-large")
                        out.write(buffer, 0, n)
                    }
                }
            } ?: throw ImportException("unreadable")
            val levels = analyse(target)
            if (levels.durationMs <= 0) throw ImportException("unreadable")
            if (levels.durationMs > MAX_DURATION_MS) throw ImportException("too-long")
            return mapOf(
                "fileName" to name,
                "name" to displayName.substringBeforeLast('.').take(80).ifBlank { "Recording" },
                "durationMs" to levels.durationMs,
                "peakDb" to levels.peakDb,
                "rmsDb" to levels.rmsDb,
            )
        } catch (e: Exception) {
            target.delete()
            throw if (e is ImportException) e else ImportException("unreadable")
        }
    }

    fun delete(fileName: String): Boolean {
        if (!EchoClip.isSafeFileName(fileName)) return false
        return File(directory, fileName).delete()
    }

    /** Deletes recordings no row refers to (after restore or a failed import). */
    fun prune(keep: Set<String>): Int {
        var n = 0
        directory.listFiles()?.forEach { if (it.name !in keep && it.delete()) n++ }
        return n
    }

    fun wipe() {
        directory.deleteRecursively()
    }

    data class Levels(val durationMs: Long, val peakDb: Double?, val rmsDb: Double?)

    /** Decodes the file once (audio track only) for its length and levels. */
    fun analyse(file: File): Levels {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw ImportException("unreadable")
            val format = extractor.getTrackFormat(track)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            val durationMs = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) / 1000 else 0L
            extractor.selectTrack(track)
            val meter = LevelMeter()
            val codec = MediaCodec.createDecoderByType(mime)
            try {
                codec.configure(format, null, null, 0)
                codec.start()
                decode(extractor, codec, meter)
            } finally {
                runCatching { codec.stop() }
                codec.release()
            }
            return Levels(durationMs, meter.peakDb, meter.rmsDb)
        } finally {
            extractor.release()
        }
    }

    private fun decode(extractor: MediaExtractor, codec: MediaCodec, meter: LevelMeter) {
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var floats = FloatArray(0)
        val deadline = System.nanoTime() + ANALYSIS_BUDGET_NS
        while (System.nanoTime() < deadline) {
            if (!inputDone) {
                val inIndex = codec.dequeueInputBuffer(10_000)
                if (inIndex >= 0) {
                    val buf = codec.getInputBuffer(inIndex)!!
                    val size = extractor.readSampleData(buf, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(inIndex, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val outIndex = codec.dequeueOutputBuffer(info, 10_000)
            if (outIndex >= 0) {
                val out = codec.getOutputBuffer(outIndex)
                if (out != null && info.size > 0) {
                    val pcmFloat = codec.outputFormat.let {
                        it.containsKey(MediaFormat.KEY_PCM_ENCODING) && it.getInteger(MediaFormat.KEY_PCM_ENCODING) == android.media.AudioFormat.ENCODING_PCM_FLOAT
                    }
                    out.position(info.offset).limit(info.offset + info.size)
                    out.order(ByteOrder.nativeOrder())
                    val n = if (pcmFloat) info.size / 4 else info.size / 2
                    if (floats.size < n) floats = FloatArray(n)
                    if (pcmFloat) {
                        val fb = out.asFloatBuffer(); fb.get(floats, 0, n)
                    } else {
                        val sb = out.asShortBuffer()
                        for (i in 0 until n) floats[i] = sb.get(i) / 32768f
                    }
                    meter.add(floats, n)
                }
                codec.releaseOutputBuffer(outIndex, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            }
        }
        // Very long decode: keep what was measured (the levels are an estimate).
    }

    private fun displayName(uri: Uri): String =
        runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        }.getOrNull() ?: "Recording"

    private fun extensionOf(name: String, mime: String?): String {
        val fromName = name.substringAfterLast('.', "").lowercase()
        if (fromName in KNOWN_EXTENSIONS) return fromName
        return when (mime) {
            "audio/mpeg" -> "mp3"
            "audio/mp4", "audio/aac", "audio/x-m4a" -> "m4a"
            "audio/ogg", "application/ogg" -> "ogg"
            "audio/opus" -> "opus"
            "audio/flac", "audio/x-flac" -> "flac"
            "audio/wav", "audio/x-wav" -> "wav"
            else -> "audio"
        }
    }

    companion object {
        const val MAX_BYTES = 25L * 1024 * 1024
        const val MAX_DURATION_MS = 10L * 60 * 1000
        private const val ANALYSIS_BUDGET_NS = 20_000_000_000L
        private val KNOWN_EXTENSIONS = setOf("mp3", "m4a", "aac", "ogg", "opus", "flac", "wav", "3gp", "amr", "mp4", "webm")

        fun directory(context: Context) = File(context.noBackupFilesDir, "echo")
    }
}
