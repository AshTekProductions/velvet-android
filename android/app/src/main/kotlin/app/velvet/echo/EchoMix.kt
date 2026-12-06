package app.velvet.echo

import kotlin.math.min

/**
 * The gain Echo applies, from the person's settings. Mirrors EchoMixer in
 * Dart (lib/echo/echo_models.dart); both are tested against the same cases.
 *
 * [clipDb] is the recording's own volume plus its normalisation. A preview
 * plays at its own level only (never the master), so the first sound of a
 * recording is always the quiet preview level. Nothing exceeds [maxDb].
 */
data class EchoMix(
    val masterDb: Double = -20.0,
    val maxDb: Double = -8.0,
    val muted: Boolean = false,
    val limiter: Boolean = true,
    val fadeInMs: Int = 150,
    val fadeOutMs: Int = 250,
    val headphonesOnly: Boolean = true,
) {
    fun gainDb(clipDb: Double, preview: Boolean): Double {
        if (clipDb <= EchoDsp.SILENT_DB) return EchoDsp.SILENT_DB
        if (preview) return min(clipDb, maxDb)
        if (muted || masterDb <= EchoDsp.SILENT_DB) return EchoDsp.SILENT_DB
        return min(masterDb + clipDb, maxDb)
    }

    companion object {
        fun fromMap(m: Map<*, *>): EchoMix {
            fun d(k: String, def: Double) = (m[k] as? Number)?.toDouble() ?: def
            fun i(k: String, def: Int) = (m[k] as? Number)?.toInt()?.coerceIn(0, 3000) ?: def
            fun b(k: String, def: Boolean) = (m[k] as? Boolean) ?: def
            return EchoMix(
                masterDb = d("masterDb", -20.0).coerceAtMost(0.0),
                maxDb = d("maxDb", -8.0).coerceAtMost(0.0),
                muted = b("muted", false),
                limiter = b("limiter", true),
                fadeInMs = i("fadeInMs", 150),
                fadeOutMs = i("fadeOutMs", 250),
                headphonesOnly = b("headphonesOnly", true),
            )
        }
    }
}

/** One clip in the queue: a private file and its non-destructive trim. */
data class EchoClip(
    val fileName: String,
    val name: String,
    val clipDb: Double,
    val startMs: Long,
    val endMs: Long?,
    val preview: Boolean,
) {
    companion object {
        private val SAFE_NAME = Regex("^[A-Za-z0-9_-]{8,64}\\.[a-z0-9]{2,5}$")

        fun isSafeFileName(name: String) = SAFE_NAME.matches(name)

        fun fromMap(m: Map<*, *>): EchoClip? {
            val file = m["fileName"] as? String ?: return null
            if (!isSafeFileName(file)) return null
            val start = (m["startMs"] as? Number)?.toLong()?.coerceAtLeast(0) ?: 0
            val end = (m["endMs"] as? Number)?.toLong()?.takeIf { it > start }
            return EchoClip(
                fileName = file,
                name = (m["name"] as? String)?.take(80) ?: "Recording",
                clipDb = ((m["clipDb"] as? Number)?.toDouble() ?: EchoDsp.SILENT_DB).coerceAtMost(EchoDsp.MAX_GAIN_DB),
                startMs = start,
                endMs = end,
                preview = m["preview"] == true,
            )
        }
    }
}
