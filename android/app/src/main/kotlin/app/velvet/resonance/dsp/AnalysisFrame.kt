package app.velvet.resonance.dsp

/**
 * One analysis step (one STFT hop) of the music, timestamped on the playback
 * timeline of the item it came from. Reused from a pool: copy with [copyFrom].
 *
 * Every value describes the signal, not instruments. The kick, snare and
 * cymbal fields are band-limited transient detectors that respond to those
 * instruments in typical mixes. They are not instrument identification (see
 * docs/RESONANCE.md › Analysis accuracy).
 */
class AnalysisFrame {
    /** Media item the audio came from (its mediaId), or null if unknown. */
    var mediaId: String? = null

    /** Centre of the analysis window, in microseconds on the item's own timeline. */
    var positionUs: Long = 0

    // ---- Level and dynamics ----
    /** RMS level of this hop, dBFS. */
    var rmsDb: Float = SILENCE_DB
    /** RMS over the last 400 ms, dBFS (unweighted; not LUFS). */
    var levelDb: Float = SILENCE_DB
    /** Slow (about 10 s) average level, dBFS. */
    var longTermDb: Float = SILENCE_DB
    /** Peak-to-RMS ratio over the last second, dB. */
    var crestDb: Float = 0f
    /** Spread of 400 ms levels so far in this item (95th − 10th percentile), dB; 0 until known. */
    var dynamicRangeDb: Float = 0f
    /** Level change against 0.5 s ago, dB (positive = louder). */
    var levelChangeDb: Float = 0f
    /** True on the frame where a sudden change of at least 6 dB is detected. */
    var suddenChange: Boolean = false
    /** Clearly quieter than the recent average, or very quiet overall. */
    var quiet: Boolean = false

    // ---- Frequency distribution (0..1, from dB scales) ----
    var bass: Float = 0f
    var mid: Float = 0f
    var treble: Float = 0f
    /** Log-spaced spectrum, [SPECTRUM_BANDS] values 0..1, 30 Hz to 16 kHz. */
    val spectrum = FloatArray(SPECTRUM_BANDS)
    /** Most recent window of the signal, [WAVEFORM_POINTS] values −1..1. */
    val waveform = FloatArray(WAVEFORM_POINTS)
    var centroidHz: Float = 0f
    /** 0 = tonal, 1 = noise-like (100 Hz–8 kHz). */
    var flatness: Float = 0f
    /** Normalised spectral change against the previous frame, 0..1. */
    var spectralChange: Float = 0f

    // ---- Harmonic / percussive split ----
    /** Share of energy in the percussive component, 0..1. */
    var percussiveness: Float = 0f
    /** Steady harmonic content in 80 Hz–1.2 kHz (sustained notes and chords), 0..1. */
    var sustained: Float = 0f
    /** Harmonic energy in the vocal range 300 Hz–3.4 kHz, 0..1. Not voice detection. */
    var vocalRange: Float = 0f

    // ---- Transients (envelopes 0..1 for display, flags on detection frames) ----
    var onset: Boolean = false
    var kick: Float = 0f
    var kickOnset: Boolean = false
    var snare: Float = 0f
    var snareOnset: Boolean = false
    var cymbal: Float = 0f
    var cymbalOnset: Boolean = false
    /** Continuous high-frequency percussive activity above 7 kHz, 0..1. */
    var highActivity: Float = 0f

    // ---- Tempo ----
    /** Estimated tempo, or 0 while unknown. */
    var tempoBpm: Float = 0f
    var tempoConfidence: Float = 0f
    /** True on the frame where a confirmed tempo change is detected. */
    var tempoChanged: Boolean = false

    fun copyFrom(o: AnalysisFrame) {
        mediaId = o.mediaId; positionUs = o.positionUs
        rmsDb = o.rmsDb; levelDb = o.levelDb; longTermDb = o.longTermDb; crestDb = o.crestDb
        dynamicRangeDb = o.dynamicRangeDb; levelChangeDb = o.levelChangeDb; suddenChange = o.suddenChange; quiet = o.quiet
        bass = o.bass; mid = o.mid; treble = o.treble
        o.spectrum.copyInto(spectrum); o.waveform.copyInto(waveform)
        centroidHz = o.centroidHz; flatness = o.flatness; spectralChange = o.spectralChange
        percussiveness = o.percussiveness; sustained = o.sustained; vocalRange = o.vocalRange
        onset = o.onset; kick = o.kick; kickOnset = o.kickOnset; snare = o.snare; snareOnset = o.snareOnset
        cymbal = o.cymbal; cymbalOnset = o.cymbalOnset; highActivity = o.highActivity
        tempoBpm = o.tempoBpm; tempoConfidence = o.tempoConfidence; tempoChanged = o.tempoChanged
    }

    companion object {
        const val SPECTRUM_BANDS = 48
        const val WAVEFORM_POINTS = 96
        const val SILENCE_DB = -96f
    }
}
