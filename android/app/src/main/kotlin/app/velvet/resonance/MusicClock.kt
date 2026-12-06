package app.velvet.resonance

import app.velvet.resonance.dsp.AnalysisFrame

/**
 * Where music playback is, for consumers off the main thread. The player
 * service publishes a snapshot whenever playback starts, pauses, seeks,
 * changes item or speed; the current position is extrapolated from it.
 * Process-wide ([shared]); nothing is polled.
 */
class MusicClock(private val now: () -> Long = { android.os.SystemClock.elapsedRealtime() }) {
    data class Snapshot(
        val mediaId: String?,
        val positionMs: Long,
        val atElapsedMs: Long,
        val playing: Boolean,
        val speed: Float,
    )

    @Volatile var snapshot: Snapshot = Snapshot(null, 0, 0, false, 1f)
        private set

    fun publish(mediaId: String?, positionMs: Long, playing: Boolean, speed: Float) {
        snapshot = Snapshot(mediaId, positionMs.coerceAtLeast(0), now(), playing, speed)
    }

    /** Position being heard now, in microseconds; frozen while paused. */
    fun positionUs(at: Long = now()): Long {
        val s = snapshot
        val ms = if (s.playing) s.positionMs + ((at - s.atElapsedMs) * s.speed).toLong() else s.positionMs
        return ms * 1000
    }

    companion object {
        val shared = MusicClock()
    }
}

/**
 * Turns the analysis of the music being heard into a requested level per
 * channel, 0..1 as a share of each channel's limit. Pure apart from the
 * envelopes it carries between calls; the session runtime applies every
 * safety cap afterwards, exactly as for patterns.
 *
 * Mapping (each value describes the sound, not instruments):
 *  - A floor from the music's loudness against its own recent average
 *    (loud passages higher, quiet ones lower), 0.25..0.75.
 *  - Channel 0 jumps with low hits (kick-like onsets) and follows the bass.
 *  - Channel 1 (and further) jumps with snare-like and cymbal-like hits and
 *    follows mid and treble energy.
 *  - Hits decay over about 300 ms. When playback pauses or no analysis is
 *    available the level falls to 0: paused music drives nothing.
 */
class MusicFollower(
    private val hub: AnalysisHub = AnalysisHub.shared,
    private val clock: MusicClock = MusicClock.shared,
) : app.velvet.core.MusicLevelSource {
    private val frame = AnalysisFrame()
    private var cursor: AnalysisHub.ReadCursor? = null
    private var low = 0.0
    private var high = 0.0
    private var lastAtMs = Long.MIN_VALUE

    /** Frames read and hits used, for diagnostics. */
    override var framesUsed: Long = 0
        private set
    override var hitsUsed: Long = 0
        private set
    var lastPositionUs: Long = -1
        private set

    /** Short description of the last result, for diagnostics. */
    override var status: String = "idle"
        private set

    override fun levels(channels: Int, atMs: Long): DoubleArray {
        val out = DoubleArray(channels)
        val snapshot = clock.snapshot
        val mediaId = snapshot.mediaId
        val dt = if (lastAtMs == Long.MIN_VALUE) 0L else (atMs - lastAtMs).coerceIn(0, 1_000)
        lastAtMs = atMs
        val decay = Math.exp(-dt / DECAY_MS)
        low *= decay
        high *= decay
        if (!snapshot.playing || mediaId == null) {
            status = if (mediaId == null) "no music loaded" else "music paused"
            low = 0.0
            high = 0.0
            return out
        }
        val c = cursor ?: hub.newCursor().also { cursor = it }
        val position = clock.positionUs()
        if (!hub.frameAt(mediaId, position, frame, c)) {
            status = "no analysis for the position being heard"
            return out
        }
        framesUsed++
        lastPositionUs = frame.positionUs
        if (frame.kickOnset) {
            low = 1.0
            hitsUsed++
        }
        if (frame.snareOnset || frame.cymbalOnset) {
            high = maxOf(high, if (frame.snareOnset) 1.0 else 0.8)
            hitsUsed++
        }
        // Loudness against the track's own recent level: -12 dB below → 0.25, at or above → 0.75.
        val relative = (frame.levelDb - frame.longTermDb).toDouble()
        val floor = if (frame.levelDb <= AnalysisFrame.SILENCE_DB + 1) 0.0 else (0.75 + relative / 24.0).coerceIn(0.25, 0.75)
        val lowBody = floor * (0.7 + 0.3 * frame.bass)
        val highBody = floor * (0.7 + 0.3 * maxOf(frame.mid, frame.treble))
        for (i in 0 until channels) {
            out[i] = if (i == 0) maxOf(lowBody, low) else maxOf(highBody, high * 0.95)
        }
        if (channels == 1) out[0] = maxOf(lowBody, low, high * 0.9)
        status = "following"
        return out
    }

    override fun release() {
        cursor?.let(hub::releaseCursor)
        cursor = null
        lastAtMs = Long.MIN_VALUE
        low = 0.0
        high = 0.0
        status = "idle"
    }

    companion object {
        const val DECAY_MS = 300.0
    }
}
