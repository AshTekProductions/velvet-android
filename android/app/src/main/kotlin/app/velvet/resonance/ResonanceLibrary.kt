package app.velvet.resonance

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Indexes music the person granted through the Storage Access Framework.
 * Reads tags and embedded artwork in place: audio is never copied. Artwork is
 * cached once per distinct image at two sizes in Velvet's private no-backup
 * storage.
 *
 * Blocking: call from a worker thread.
 */
class ResonanceLibrary(context: Context) {
    private val app = context.applicationContext
    private val resolver: ContentResolver = app.contentResolver
    private val artDir: File = ResonanceService.artDirectory(app)

    /** Keeps access across restarts. Returns false if Android refused. */
    fun persist(uri: Uri): Boolean = try {
        resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        true
    } catch (_: SecurityException) {
        false
    }

    fun release(uri: Uri) {
        runCatching { resolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    }

    fun releaseAll() {
        resolver.persistedUriPermissions.forEach { release(it.uri) }
    }

    /** URIs (folders and single files) Velvet still has lasting access to. */
    fun grants(): List<String> = resolver.persistedUriPermissions.filter { it.isReadPermission }.map { it.uri.toString() }

    /**
     * Walks [tree] and reports every supported audio file. Files whose size
     * and modification time match [known] are reported as unchanged without
     * being opened. Stops early if [cancelled] returns true.
     */
    fun scanTree(
        tree: Uri,
        known: Map<String, Pair<Long, Long>>,
        cancelled: () -> Boolean,
        onTrack: (Map<String, Any?>) -> Unit,
    ): ScanSummary {
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        var found = 0
        var unreadable = 0
        val pending = ArrayDeque<Pair<String, String>>() // documentId, relative path
        pending.add(rootId to "")
        var visited = 0
        while (pending.isNotEmpty() && !cancelled()) {
            val (dirId, path) = pending.removeFirst()
            if (++visited > MAX_FOLDERS) break
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, dirId)
            val files = mutableListOf<Doc>()
            var cover: Uri? = null
            try {
                resolver.query(children, DOC_COLUMNS, null, null, null)?.use { c ->
                    while (c.moveToNext()) {
                        val id = c.getString(0) ?: continue
                        val name = c.getString(1) ?: continue
                        val mime = c.getString(2) ?: ""
                        if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                            if (!name.startsWith(".") && path.count { it == '/' } < MAX_DEPTH) {
                                pending.add(id to if (path.isEmpty()) name else "$path/$name")
                            }
                            continue
                        }
                        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
                        if (name.lowercase() in COVER_NAMES) cover = uri
                        if (isSupportedAudio(name, mime)) {
                            files += Doc(uri, name, mime, if (c.isNull(3)) -1 else c.getLong(3), if (c.isNull(4)) 0 else c.getLong(4))
                        }
                    }
                }
            } catch (_: Exception) {
                continue // A folder that can't be listed (removed or revoked) is skipped.
            }
            for (doc in files) {
                if (cancelled()) break
                found++
                val previous = known[doc.uri.toString()]
                val record = if (previous != null && previous.first == doc.size && previous.second == doc.modified) {
                    base(doc, tree, path, STATUS_UNCHANGED)
                } else {
                    describe(doc, tree, path, cover)
                }
                if (record["status"] == STATUS_UNREADABLE) unreadable++
                onTrack(record)
            }
        }
        // `found` counts readable tracks; unreadable ones are reported separately.
        return ScanSummary(found - unreadable, unreadable, cancelled())
    }

    /** One individually imported file. */
    fun describeFile(uri: Uri): Map<String, Any?> {
        var name = uri.lastPathSegment ?: "Track"
        var size = -1L
        var modified = 0L
        var mime = resolver.getType(uri) ?: ""
        try {
            resolver.query(uri, DOC_COLUMNS, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    name = c.getString(1) ?: name
                    mime = c.getString(2) ?: mime
                    size = if (c.isNull(3)) -1 else c.getLong(3)
                    modified = if (c.isNull(4)) 0 else c.getLong(4)
                }
            }
        } catch (_: Exception) {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    name = c.getString(0) ?: name
                    size = if (c.isNull(1)) -1 else c.getLong(1)
                }
            }
        }
        if (!isSupportedAudio(name, mime)) return mapOf("uri" to uri.toString(), "displayName" to name, "status" to STATUS_UNSUPPORTED)
        return describe(Doc(uri, name, mime, size, modified), null, "", null)
    }

    /**
     * Which of [uris] can still be opened. A file whose folder access was
     * revoked, or that was deleted or moved, reports false.
     */
    fun available(uris: List<String>): Map<String, Boolean> {
        val result = HashMap<String, Boolean>(uris.size)
        for (u in uris) {
            result[u] = try {
                resolver.query(Uri.parse(u), arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID), null, null, null)?.use { it.moveToFirst() } ?: false
            } catch (_: Exception) {
                false
            }
        }
        return result
    }

    fun clearArtwork() {
        artDir.listFiles()?.forEach { it.delete() }
    }

    /** Deletes cached artwork not in [keep] (art keys still used by the library). */
    fun pruneArtwork(keep: Set<String>) {
        artDir.listFiles()?.forEach { f ->
            val key = f.name.substringBefore('_').substringBefore('.')
            if (key !in keep) f.delete()
        }
    }

    private data class Doc(val uri: Uri, val name: String, val mime: String, val size: Long, val modified: Long)

    private fun base(doc: Doc, tree: Uri?, path: String, status: String): MutableMap<String, Any?> = mutableMapOf(
        "uri" to doc.uri.toString(),
        "folderUri" to tree?.toString(),
        "relativePath" to path,
        "displayName" to doc.name,
        "size" to doc.size,
        "modified" to doc.modified,
        "status" to status,
    )

    private fun describe(doc: Doc, tree: Uri?, path: String, folderCover: Uri?): Map<String, Any?> {
        val record = base(doc, tree, path, STATUS_OK)
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(app, doc.uri)
            val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            val hasAudio = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO)
            if (hasAudio != "yes" && (duration == null || duration <= 0)) {
                record["status"] = STATUS_UNREADABLE
                return record
            }
            fun tag(key: Int) = retriever.extractMetadata(key)?.trim()?.takeIf { it.isNotEmpty() }?.take(MAX_TAG)
            record["title"] = tag(MediaMetadataRetriever.METADATA_KEY_TITLE)
            record["artist"] = tag(MediaMetadataRetriever.METADATA_KEY_ARTIST)
            record["album"] = tag(MediaMetadataRetriever.METADATA_KEY_ALBUM)
            record["albumArtist"] = tag(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST)
            record["genre"] = tag(MediaMetadataRetriever.METADATA_KEY_GENRE)
            record["trackNo"] = leadingNumber(tag(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER))
            record["discNo"] = leadingNumber(tag(MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER))
            record["year"] = leadingNumber(tag(MediaMetadataRetriever.METADATA_KEY_YEAR))?.takeIf { it in 1000..3000 }
            record["durationMs"] = duration
            record["mime"] = tag(MediaMetadataRetriever.METADATA_KEY_MIMETYPE) ?: doc.mime
            val picture = runCatching { retriever.embeddedPicture }.getOrNull()
            record["artKey"] = picture?.let(::cacheArtwork) ?: folderCover?.let(::cacheFolderCover)
        } catch (_: Exception) {
            record["status"] = STATUS_UNREADABLE
        } finally {
            runCatching { retriever.release() }
        }
        return record
    }

    private fun cacheFolderCover(uri: Uri): String? = try {
        resolver.openInputStream(uri)?.use { input ->
            val bytes = input.readNBytesCompat(MAX_COVER_BYTES)
            if (bytes == null) null else cacheArtwork(bytes)
        }
    } catch (_: Exception) {
        null
    }

    /** Stores [bytes] as a 720 px and a 160 px JPEG, keyed by content. Returns the key. */
    fun cacheArtwork(bytes: ByteArray): String? {
        if (bytes.isEmpty() || bytes.size > MAX_COVER_BYTES) return null
        val key = sha1(bytes)
        val large = File(artDir, "$key.jpg")
        val small = File(artDir, "${key}_s.jpg")
        if (large.isFile && small.isFile) return key
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= LARGE_PX) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        try {
            write(scaled(decoded, LARGE_PX), large)
            write(scaled(decoded, SMALL_PX), small)
        } finally {
            decoded.recycle()
        }
        return key
    }

    private fun scaled(b: Bitmap, edge: Int): Bitmap {
        val longest = max(b.width, b.height)
        if (longest <= edge) return b
        val f = edge.toFloat() / longest
        return Bitmap.createScaledBitmap(b, (b.width * f).roundToInt().coerceAtLeast(1), (b.height * f).roundToInt().coerceAtLeast(1), true)
    }

    private fun write(b: Bitmap, file: File) {
        val tmp = File(file.parentFile, file.name + ".tmp")
        FileOutputStream(tmp).use { b.compress(Bitmap.CompressFormat.JPEG, 86, it) }
        tmp.renameTo(file)
    }

    data class ScanSummary(val found: Int, val unreadable: Int, val cancelled: Boolean)

    companion object {
        const val STATUS_OK = "ok"
        const val STATUS_UNCHANGED = "unchanged"
        const val STATUS_UNREADABLE = "unreadable"
        const val STATUS_UNSUPPORTED = "unsupported"
        const val LARGE_PX = 720
        const val SMALL_PX = 160
        private const val MAX_TAG = 300
        private const val MAX_DEPTH = 12
        private const val MAX_FOLDERS = 20_000
        private const val MAX_COVER_BYTES = 12 * 1024 * 1024

        private val DOC_COLUMNS = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )

        val EXTENSIONS = setOf("mp3", "flac", "wav", "wave", "aac", "m4a", "mp4a", "ogg", "oga", "opus")
        val MIME_TYPES = setOf(
            "audio/mpeg", "audio/mp3", "audio/flac", "audio/x-flac", "audio/wav", "audio/x-wav", "audio/wave",
            "audio/vnd.wave", "audio/aac", "audio/aacp", "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/ogg",
            "application/ogg", "audio/opus", "audio/x-opus+ogg", "audio/vorbis", "audio/x-vorbis+ogg",
        )
        private val COVER_NAMES = setOf("cover.jpg", "cover.jpeg", "cover.png", "folder.jpg", "folder.png", "front.jpg", "front.png", "album.jpg")

        /** True for the formats Resonance plays. Extension wins over a generic MIME type. */
        fun isSupportedAudio(name: String, mime: String): Boolean {
            val ext = name.substringAfterLast('.', "").lowercase()
            if (ext.isNotEmpty() && ext in EXTENSIONS) return true
            if (ext == "mp4" || ext.isEmpty()) return mime.lowercase() in MIME_TYPES && !mime.startsWith("video")
            return false
        }

        /** "3/12" → 3. */
        fun leadingNumber(text: String?): Int? = text?.trim()?.takeWhile { it.isDigit() }?.toIntOrNull()

        fun sha1(bytes: ByteArray): String =
            MessageDigest.getInstance("SHA-1").digest(bytes).joinToString("") { "%02x".format(it) }

        private fun java.io.InputStream.readNBytesCompat(limit: Int): ByteArray? {
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = read(buf)
                if (n < 0) break
                out.write(buf, 0, n)
                if (out.size() > limit) return null
            }
            return out.toByteArray()
        }
    }
}
