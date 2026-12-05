package app.velvet.platform

import android.content.Context
import android.util.AtomicFile
import app.velvet.core.SessionRecord
import app.velvet.core.SessionSnapshot
import app.velvet.core.StopConfirmation
import app.velvet.core.StopReason
import app.velvet.security.KeystoreCipher
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException

/**
 * Durable hand-off of finished sessions from the native session core to the
 * Flutter archive. A session can end while the UI is not running, so the
 * record is written here (encrypted, atomic) and committed to the database
 * by the UI later; only then is it deleted ([acknowledge]).
 *
 * Also keeps an "active session" marker so a session interrupted by process
 * death is recorded truthfully as APP_TERMINATED rather than lost.
 */
class SessionOutbox(context: Context) {
    private val dir = File(context.filesDir, "outbox")
    private val markerFile = AtomicFile(File(dir, "active.marker"))
    private val cipher = KeystoreCipher(KEY_ALIAS)

    data class Pending(val id: String, val json: String)

    data class DrainResult(val records: List<Pending>, val unreadable: Int)

    @Synchronized
    fun write(record: SessionRecord) {
        ensureDir()
        enforceBound()
        writeEncrypted(AtomicFile(File(dir, record.sessionId + RECORD_SUFFIX)), SessionCodec.recordToJson(record))
    }

    @Synchronized
    fun writeMarker(snapshot: SessionSnapshot) {
        if (snapshot.sessionId == null) return
        ensureDir()
        writeEncrypted(markerFile, SessionCodec.markerToJson(snapshot))
    }

    @Synchronized
    fun clearMarker() {
        markerFile.delete()
    }

    /**
     * If a marker survived (process was killed mid-session), convert it into an
     * APP_TERMINATED record with an approximate duration and UNCONFIRMED stop.
     */
    @Synchronized
    fun recoverInterruptedSession(): Boolean {
        if (!markerFile.baseFile.exists()) return false
        val json = try {
            JSONObject(readEncrypted(markerFile))
        } catch (e: GeneralSecurityException) {
            null
        } catch (e: IOException) {
            null
        } catch (e: JSONException) {
            null
        } catch (e: IllegalArgumentException) {
            null
        }
        if (json == null || !json.has("sessionId")) {
            // Unreadable marker: a session was interrupted but its details are lost.
            markerFile.delete()
            return true
        }
        if (File(dir, json.getString("sessionId") + RECORD_SUFFIX).exists()) {
            // The session finished normally; the process died before the marker was cleared.
            markerFile.delete()
            return false
        }
        val record = SessionRecord(
            sessionId = json.getString("sessionId"),
            sessionName = json.optString("sessionName"),
            startedAtWallMs = json.optLong("startedAtWallMs"),
            durationMs = json.optLong("elapsedMs"),
            durationApproximate = true,
            stopReason = StopReason.APP_TERMINATED,
            stopConfirmation = StopConfirmation.UNCONFIRMED,
            spec = json.optJSONObject("spec")?.let { SessionCodec.specFromMap(it.toMap()) },
            deviceModel = null,
            peakPercent = 0,
            averagePercent = 0,
            samples = emptyList(),
            sampleIntervalMs = 1000L,
        )
        write(record)
        markerFile.delete()
        return true
    }

    @Synchronized
    fun drain(): DrainResult {
        val files = dir.listFiles { f -> f.name.endsWith(RECORD_SUFFIX) }?.sortedBy { it.name } ?: return DrainResult(emptyList(), 0)
        val records = mutableListOf<Pending>()
        var unreadable = 0
        for (file in files) {
            try {
                records += Pending(file.name.removeSuffix(RECORD_SUFFIX), readEncrypted(AtomicFile(file)))
            } catch (e: GeneralSecurityException) {
                unreadable++
                file.delete()
            } catch (e: IOException) {
                unreadable++
                file.delete()
            } catch (e: IllegalArgumentException) {
                unreadable++
                file.delete()
            }
        }
        return DrainResult(records, unreadable)
    }

    @Synchronized
    fun acknowledge(ids: List<String>) {
        for (id in ids) {
            if (id.all { it.isLetterOrDigit() || it == '-' }) AtomicFile(File(dir, id + RECORD_SUFFIX)).delete()
        }
    }

    @Synchronized
    fun wipe() {
        dir.deleteRecursively()
        try {
            cipher.deleteKey()
        } catch (e: GeneralSecurityException) {
            // Key already absent or keystore unavailable; files are gone either way.
        }
    }

    private fun ensureDir() {
        if (!dir.exists() && !dir.mkdirs()) throw IOException("Cannot create outbox")
    }

    private fun enforceBound() {
        val files = dir.listFiles { f -> f.name.endsWith(RECORD_SUFFIX) } ?: return
        if (files.size < MAX_PENDING) return
        files.sortedBy { it.lastModified() }.take(files.size - MAX_PENDING + 1).forEach { it.delete() }
    }

    private fun writeEncrypted(file: AtomicFile, text: String) {
        val bytes = cipher.encrypt(text.toByteArray(Charsets.UTF_8))
        val out = file.startWrite()
        try {
            out.write(bytes)
            file.finishWrite(out)
        } catch (e: IOException) {
            file.failWrite(out)
            throw e
        }
    }

    private fun readEncrypted(file: AtomicFile): String {
        val bytes = file.readFully()
        require(bytes.size <= MAX_FILE_BYTES) { "outbox file too large" }
        return String(cipher.decrypt(bytes), Charsets.UTF_8)
    }

    private fun JSONObject.toMap(): Map<String, Any?> = keys().asSequence().associateWith { opt(it) }

    companion object {
        private const val KEY_ALIAS = "velvet_outbox_v1"
        private const val RECORD_SUFFIX = ".rec"
        private const val MAX_PENDING = 200
        private const val MAX_FILE_BYTES = 256 * 1024
    }
}
