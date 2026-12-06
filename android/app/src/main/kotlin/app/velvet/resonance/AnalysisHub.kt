package app.velvet.resonance

import app.velvet.resonance.dsp.AnalysisFrame
import app.velvet.resonance.dsp.EqualiserSettings

/**
 * Hand-over point between the audio thread (which analyses audio shortly
 * before it is heard) and the UI (which shows the frame for the position
 * actually playing). Holds a bounded ring of recent frames and nothing else:
 * no decoded audio is kept.
 *
 * Also carries the settings the audio thread reads: equaliser and analysis
 * sensitivity. One instance per process ([shared]).
 */
class AnalysisHub(capacity: Int = DEFAULT_CAPACITY) {
    private val ring = Array(capacity) { AnalysisFrame() }
    private var head = 0
    private var count = 0
    private val lock = Any()

    /**
     * Where one reader last read, so transient flags between its reads are
     * merged for it alone. Each consumer (the visualiser, the music follower)
     * has its own, so one never takes another's onsets.
     */
    class ReadCursor {
        internal var mediaId: String? = null
        internal var positionUs = Long.MIN_VALUE
    }

    /** The visualiser's cursor (the default reader). */
    private val uiCursor = ReadCursor()
    private val cursors = mutableListOf(uiCursor)

    /** Frames committed since the process started, for diagnostics. */
    @Volatile var committedFrames: Long = 0
        private set

    /** Analysis timestamp of the newest committed frame, for diagnostics. */
    @Volatile var newestPositionUs: Long = -1
        private set

    /** A new independent reader. */
    fun newCursor(): ReadCursor = synchronized(lock) { ReadCursor().also { cursors += it } }

    fun releaseCursor(cursor: ReadCursor) {
        synchronized(lock) { if (cursor !== uiCursor) cursors.remove(cursor) }
    }

    @Volatile var equaliser: EqualiserSettings = EqualiserSettings.FLAT
        private set
    @Volatile var equaliserVersion: Int = 0
        private set
    @Volatile var sensitivity: Float = 1f

    /**
     * The item expected after the current one (set on the main thread). Used
     * by the audio thread when a gapless transition arrives without a flush.
     */
    @Volatile var upcoming: Upcoming? = null

    data class Upcoming(val mediaId: String, val durationUs: Long)

    fun setEqualiser(settings: EqualiserSettings) {
        equaliser = settings
        equaliserVersion++
    }

    /** Audio thread: stores a copy of [frame]. */
    fun commit(frame: AnalysisFrame) {
        synchronized(lock) {
            ring[head].copyFrom(frame)
            head = (head + 1) % ring.size
            if (count < ring.size) count++
            committedFrames++
            newestPositionUs = frame.positionUs
        }
    }

    /** Drops every frame that is not from [mediaId] (null: drop all). */
    fun discardExcept(mediaId: String?) {
        synchronized(lock) {
            if (mediaId == null) {
                count = 0
            } else {
                // Frames are contiguous per item; keep the newest run of [mediaId].
                var kept = 0
                for (i in 0 until count) {
                    val f = ring[(head - 1 - i + ring.size) % ring.size]
                    if (f.mediaId != mediaId) break
                    kept++
                }
                count = kept
            }
            cursors.forEach { it.positionUs = Long.MIN_VALUE }
            newestPositionUs = -1
        }
    }

    /**
     * Copies into [out] the newest frame of [mediaId] at or before
     * [positionUs] (the position being heard). Transient and change flags of
     * every frame since the previous read are merged in, so none is lost
     * between UI updates. Returns false if no frame within [MAX_GAP_US].
     */
    fun frameAt(mediaId: String, positionUs: Long, out: AnalysisFrame, cursor: ReadCursor = uiCursor): Boolean = synchronized(lock) {
        val lastReadMediaId = cursor.mediaId
        val lastReadPositionUs = cursor.positionUs
        var best: AnalysisFrame? = null
        for (i in 0 until count) {
            val f = ring[(head - 1 - i + ring.size) % ring.size]
            if (f.mediaId != mediaId) continue
            if (f.positionUs <= positionUs) {
                best = f
                break
            }
        }
        if (best == null || positionUs - best.positionUs > MAX_GAP_US) return false
        out.copyFrom(best)
        val from = if (lastReadMediaId == mediaId && lastReadPositionUs < best.positionUs &&
            best.positionUs - lastReadPositionUs < MAX_MERGE_US
        ) lastReadPositionUs else best.positionUs - 1
        for (i in 0 until count) {
            val f = ring[(head - 1 - i + ring.size) % ring.size]
            if (f.mediaId != mediaId || f.positionUs > best.positionUs) continue
            if (f.positionUs <= from) break
            out.onset = out.onset || f.onset
            out.kickOnset = out.kickOnset || f.kickOnset
            out.snareOnset = out.snareOnset || f.snareOnset
            out.cymbalOnset = out.cymbalOnset || f.cymbalOnset
            out.suddenChange = out.suddenChange || f.suddenChange
            out.tempoChanged = out.tempoChanged || f.tempoChanged
        }
        cursor.mediaId = mediaId
        cursor.positionUs = best.positionUs
        true
    }

    /** Frames currently held (tests and diagnostics). */
    fun size(): Int = synchronized(lock) { count }

    companion object {
        /** About six seconds at 86 frames a second: more than the audio output buffer. */
        const val DEFAULT_CAPACITY = 512
        private const val MAX_GAP_US = 250_000L
        private const val MAX_MERGE_US = 500_000L

        val shared = AnalysisHub()
    }
}
