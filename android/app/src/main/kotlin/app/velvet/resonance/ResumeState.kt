package app.velvet.resonance

import android.util.AtomicFile
import app.velvet.resonance.dsp.Equaliser
import app.velvet.resonance.dsp.EqualiserSettings
import app.velvet.security.KeystoreCipher
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** A track as the player knows it. [id] is the library's track id. */
data class QueueItem(
    val id: String,
    val uri: String,
    val title: String,
    val artist: String?,
    val album: String?,
    val artPath: String?,
    val durationMs: Long?,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("uri", uri).put("title", title)
        .put("artist", artist ?: JSONObject.NULL).put("album", album ?: JSONObject.NULL)
        .put("art", artPath ?: JSONObject.NULL).put("durationMs", durationMs ?: JSONObject.NULL)

    companion object {
        fun fromJson(o: JSONObject): QueueItem? {
            val id = o.optString("id").takeIf { it.isNotEmpty() } ?: return null
            val uri = o.optString("uri").takeIf { it.startsWith("content://") } ?: return null
            return QueueItem(
                id = id,
                uri = uri,
                title = o.optString("title").ifEmpty { "Untitled" },
                artist = o.optStringOrNull("artist"),
                album = o.optStringOrNull("album"),
                artPath = o.optStringOrNull("art"),
                durationMs = if (o.isNull("durationMs")) null else o.optLong("durationMs").takeIf { it > 0 },
            )
        }

        /** From the platform channel: a map with the same keys. */
        fun fromMap(m: Map<*, *>): QueueItem? {
            val o = JSONObject()
            for ((k, v) in m) if (k is String) o.put(k, v ?: JSONObject.NULL)
            return fromJson(o)
        }
    }
}

private fun JSONObject.optStringOrNull(key: String): String? =
    if (isNull(key)) null else optString(key).takeIf { it.isNotEmpty() }

/**
 * What Resonance restores after a restart: the queue, where it was, and the
 * audio settings the service needs before the UI is running. Never restores
 * playing: playback always resumes paused.
 */
data class ResumeState(
    val queue: List<QueueItem>,
    val index: Int,
    val positionMs: Long,
    val shuffle: Boolean,
    val repeatMode: Int,
    val volume: Float,
    val muted: Boolean,
    val equaliser: EqualiserSettings,
    val sensitivity: Float,
) {
    fun encode(): ByteArray = JSONObject()
        .put("v", 1)
        .put("queue", JSONArray().also { a -> queue.forEach { a.put(it.toJson()) } })
        .put("index", index).put("positionMs", positionMs)
        .put("shuffle", shuffle).put("repeat", repeatMode)
        .put("volume", volume.toDouble()).put("muted", muted)
        .put("eqEnabled", equaliser.enabled)
        .put("eqGains", JSONArray().also { a -> equaliser.gainsDb.forEach { a.put(it.toDouble()) } })
        .put("sensitivity", sensitivity.toDouble())
        .toString().toByteArray(Charsets.UTF_8)

    companion object {
        val EMPTY = ResumeState(emptyList(), 0, 0, false, 0, 1f, false, EqualiserSettings.FLAT, 1f)
        const val MAX_QUEUE = 5_000

        /** Never throws: anything unreadable yields null. */
        fun decode(bytes: ByteArray): ResumeState? = try {
            val o = JSONObject(String(bytes, Charsets.UTF_8))
            if (o.optInt("v") != 1) {
                null
            } else {
                val arr = o.optJSONArray("queue") ?: JSONArray()
                val queue = (0 until minOf(arr.length(), MAX_QUEUE)).mapNotNull { i -> arr.optJSONObject(i)?.let(QueueItem::fromJson) }
                val gains = o.optJSONArray("eqGains")
                val eq = if (gains != null && gains.length() == Equaliser.BANDS) {
                    EqualiserSettings(o.optBoolean("eqEnabled"), List(Equaliser.BANDS) { gains.optDouble(it, 0.0).toFloat().coerceIn(-12f, 12f) })
                } else {
                    EqualiserSettings.FLAT
                }
                ResumeState(
                    queue = queue,
                    index = o.optInt("index").coerceIn(0, (queue.size - 1).coerceAtLeast(0)),
                    positionMs = o.optLong("positionMs").coerceAtLeast(0),
                    shuffle = o.optBoolean("shuffle"),
                    repeatMode = o.optInt("repeat").coerceIn(0, 2),
                    volume = o.optDouble("volume", 1.0).toFloat().coerceIn(0f, 1f),
                    muted = o.optBoolean("muted"),
                    equaliser = eq,
                    sensitivity = o.optDouble("sensitivity", 1.0).toFloat().coerceIn(0.5f, 2f),
                )
            }
        } catch (_: Exception) {
            null
        }
    }
}

/** Encrypted (Keystore AES-GCM), atomically written resume file in no-backup storage. */
class ResumeStore(dir: File, private val cipher: KeystoreCipher = KeystoreCipher(KEY_ALIAS)) {
    private val file = AtomicFile(File(dir, "resume.bin"))

    fun read(): ResumeState? = try {
        val blob = file.readFully()
        ResumeState.decode(cipher.decrypt(blob))
    } catch (_: Exception) {
        null
    }

    fun write(state: ResumeState) {
        if (state.queue.isEmpty()) {
            clear()
            return
        }
        val out = file.startWrite()
        try {
            out.write(cipher.encrypt(state.encode()))
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
        }
    }

    fun clear() {
        file.delete()
    }

    /** Wipe: the file and its key. */
    fun destroy() {
        clear()
        runCatching { cipher.deleteKey() }
    }

    companion object {
        const val KEY_ALIAS = "velvet_resonance_resume"
    }
}
