package app.velvet.resonance.dsp

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Real-time music analysis on mono PCM: a short-time Fourier transform
 * (Hann window, 75 % overlap), a causal harmonic/percussive split by median
 * filtering, band-limited spectral-flux onset detectors with adaptive
 * thresholds, autocorrelation tempo estimation and level dynamics.
 *
 * Single-threaded: call from the audio thread only. Allocates nothing after
 * construction. Each completed hop produces one [AnalysisFrame] through the
 * callback given to [push]; frames are emitted one hop late so a transient
 * can be confirmed as a peak before its frame is published.
 *
 * Timestamps are on the media item's timeline: [reset] gives the position of
 * the next sample, and every frame's position is the centre of its window.
 */
class MusicAnalyser(val sampleRate: Int) {
    val fftSize: Int = if (sampleRate <= 48_000) 2048 else 4096
    val hop: Int = fftSize / 4
    private val hopSec = hop.toFloat() / sampleRate
    private val fft = RealFft(fftSize)
    private val bins = fftSize / 2 + 1
    private val maxBin = min(bins - 1, bin(16_000f))

    /** Test hook: onset functions (all, kick, snare, cymbal) and frame position per hop. */
    internal var probe: ((Long, FloatArray) -> Unit)? = null

    /** 0.5 (fewer detections) .. 2.0 (more). Applied to onset thresholds. */
    @Volatile var sensitivity: Float = 1f

    // ---- Sample history ----
    private val ring = FloatArray(fftSize)
    private var writeIndex = 0
    private var sinceFrame = 0
    private var samplesSinceReset = 0L
    private var basePositionUs = 0L
    private var mediaId: String? = null
    private val window = FloatArray(fftSize)
    private var hopSumSq = 0.0
    private var hopPeak = 0f
    private var hopCount = 0

    // ---- Spectra ----
    private val mag = FloatArray(bins)
    private val history = Array(TIME_MEDIAN) { FloatArray(maxBin + 1) }
    private var historyCount = 0
    private var historyIndex = 0
    private val harm = FloatArray(maxBin + 1)
    private val perc = FloatArray(maxBin + 1)
    private val logMag = FloatArray(maxBin + 1)
    private val prevLogMag = FloatArray(maxBin + 1)
    private val logPerc = FloatArray(maxBin + 1)
    private val prevLogPerc = FloatArray(maxBin + 1)
    private val scratch = FloatArray(FREQ_MEDIAN)
    private var haveSpectrum = false

    // ---- Display bands ----
    private val bandLo = IntArray(AnalysisFrame.SPECTRUM_BANDS)
    private val bandHi = IntArray(AnalysisFrame.SPECTRUM_BANDS)

    // ---- Detectors (thresholds adapt over about half a second) ----
    private val framesPerSecond = 1f / hopSec
    private val onsetAll = OnsetDetector(frames(0.05f))
    private val onsetKick = OnsetDetector(frames(0.10f))
    private val onsetSnare = OnsetDetector(frames(0.10f))
    private val onsetCymbal = OnsetDetector(frames(0.06f))
    private val envelopeDecay = exp(-hopSec / 0.15f)
    private var kickEnv = 0f
    private var snareEnv = 0f
    private var cymbalEnv = 0f
    private var fluxMean = 0f
    private var lastKickFlux = 0f
    private var lastCrackFlux = 0f
    private var lastCymbalFlux = 0f
    private val recentRms = FloatArray(4) { AnalysisFrame.SILENCE_DB }
    private var recentRmsIndex = 0

    // ---- Dynamics ----
    private val level400 = RunningSum(frames(0.4f))
    private val second = RunningSum(frames(1f))
    private val peaks = FloatArray(frames(1f))
    private var peakIndex = 0
    private val levelHistory = FloatArray(frames(0.5f))
    private var levelHistoryIndex = 0
    private var frameCount = 0L
    private var longTermMs = 0.0
    private var framesSinceSudden = Int.MAX_VALUE / 2
    private val rangeHistogram = IntArray(RANGE_BINS)
    private var rangeTotal = 0
    private var dynamicRange = 0f
    private var sustainedEma = 0f
    private var vocalEma = 0f
    private var highEma = 0f
    private var prevHarmonicDb = AnalysisFrame.SILENCE_DB

    // ---- Tempo ----
    private val tempoOdf = FloatArray(frames(TEMPO_WINDOW_SEC))
    private var tempoIndex = 0
    private var tempoFilled = 0
    private var tempoCountdown = frames(1f)
    private var confirmedBpm = 0f
    private var confidence = 0f
    private var candidateBpm = 0f
    private var candidateCount = 0

    // ---- Output (emitted one hop late) ----
    private var pending = AnalysisFrame()
    private var current = AnalysisFrame()
    private var hasPending = false

    init {
        val lowHz = 30f
        val highHz = min(16_000f, sampleRate / 2f)
        val n = AnalysisFrame.SPECTRUM_BANDS
        for (b in 0 until n) {
            val f0 = lowHz * (highHz / lowHz).pow(b / n.toFloat())
            val f1 = lowHz * (highHz / lowHz).pow((b + 1) / n.toFloat())
            bandLo[b] = bin(f0).coerceIn(1, maxBin)
            bandHi[b] = max(bandLo[b], bin(f1) - 1).coerceIn(1, maxBin)
        }
        reset(0, null)
    }

    /** Starts a new stream (track change or seek). Discards all earlier analysis. */
    fun reset(positionUs: Long, mediaId: String?) {
        this.mediaId = mediaId
        basePositionUs = positionUs
        samplesSinceReset = 0
        ring.fill(0f)
        writeIndex = 0
        sinceFrame = 0
        hopSumSq = 0.0; hopPeak = 0f; hopCount = 0
        history.forEach { it.fill(0f) }
        historyCount = 0; historyIndex = 0
        prevLogMag.fill(0f); prevLogPerc.fill(0f)
        haveSpectrum = false
        listOf(onsetAll, onsetKick, onsetSnare, onsetCymbal).forEach { it.reset() }
        kickEnv = 0f; snareEnv = 0f; cymbalEnv = 0f; fluxMean = 0f
        lastKickFlux = 0f; lastCrackFlux = 0f; lastCymbalFlux = 0f
        recentRms.fill(AnalysisFrame.SILENCE_DB); recentRmsIndex = 0
        level400.reset(); second.reset()
        peaks.fill(0f); peakIndex = 0
        levelHistory.fill(AnalysisFrame.SILENCE_DB); levelHistoryIndex = 0
        frameCount = 0; longTermMs = 0.0; framesSinceSudden = Int.MAX_VALUE / 2
        rangeHistogram.fill(0); rangeTotal = 0; dynamicRange = 0f
        sustainedEma = 0f; vocalEma = 0f; highEma = 0f
        prevHarmonicDb = AnalysisFrame.SILENCE_DB
        tempoOdf.fill(0f); tempoIndex = 0; tempoFilled = 0; tempoCountdown = frames(1f)
        confirmedBpm = 0f; confidence = 0f; candidateBpm = 0f; candidateCount = 0
        hasPending = false
    }

    /** Feeds [count] mono samples (−1..1). Calls [emit] for every finished frame. */
    fun push(samples: FloatArray, count: Int, emit: (AnalysisFrame) -> Unit) {
        for (i in 0 until count) {
            val s = samples[i]
            ring[writeIndex] = s
            writeIndex = (writeIndex + 1) and (fftSize - 1)
            hopSumSq += (s * s).toDouble()
            val a = abs(s)
            if (a > hopPeak) hopPeak = a
            hopCount++
            samplesSinceReset++
            if (++sinceFrame == hop) {
                sinceFrame = 0
                analyse(emit)
            }
        }
    }

    private fun analyse(emit: (AnalysisFrame) -> Unit) {
        for (i in 0 until fftSize) window[i] = ring[(writeIndex + i) and (fftSize - 1)]
        fft.magnitudes(window, mag)
        val f = current
        f.mediaId = mediaId
        f.positionUs = basePositionUs + (samplesSinceReset - fftSize / 2) * 1_000_000L / sampleRate
        f.suddenChange = false
        f.tempoChanged = false
        f.onset = false; f.kickOnset = false; f.snareOnset = false; f.cymbalOnset = false

        separate()
        levelAndDynamics(f)
        spectrumFeatures(f)

        // Onset detection functions: half-wave rectified log-spectral flux,
        // band-limited, on the percussive component for drum-like transients.
        val all = flux(logMag, prevLogMag, bin(50f), maxBin)
        val kick = flux(logPerc, prevLogPerc, bin(40f), bin(130f))
        val body = flux(logPerc, prevLogPerc, bin(150f), bin(350f))
        val crack = flux(logPerc, prevLogPerc, bin(1_200f), bin(6_000f))
        val snare = sqrt(body * crack)
        val cymbal = flux(logPerc, prevLogPerc, bin(7_000f), maxBin)
        val kickNow = kick
        val crackNow = crack
        val cymbalNow = cymbal
        logMag.copyInto(prevLogMag)
        logPerc.copyInto(prevLogPerc)
        val valid = haveSpectrum
        probe?.invoke(f.positionUs, floatArrayOf(all, kick, body, crack, cymbal))
        haveSpectrum = true

        fluxMean += (all - fluxMean) * (hopSec / 0.5f).coerceAtMost(1f)
        f.spectralChange = (all / (2f * fluxMean + 1e-3f)).coerceIn(0f, 1f)

        // Thresholds: mean + k·deviation + floor. Higher sensitivity lowers k.
        val k = 1.6f / sensitivity.coerceIn(0.5f, 2f)
        // Gate on the whole window (four hops), not just the newest hop: a
        // transient in the middle of the window is followed by a quiet hop.
        recentRms[recentRmsIndex] = f.rmsDb
        recentRmsIndex = (recentRmsIndex + 1) % recentRms.size
        val audible = recentRms.max() > -55f
        val sAll = onsetAll.step(if (valid) all else 0f, k, 0.020f, audible)
        val sKick = onsetKick.step(if (valid) kick else 0f, k, 0.10f, audible)
        val sSnare = onsetSnare.step(if (valid) snare else 0f, k, 0.012f, audible)
        val sCymbal = onsetCymbal.step(if (valid) cymbal else 0f, k, 0.012f, audible)

        tempo(if (valid) all else 0f, f)

        if (hasPending) {
            val p = pending
            p.onset = sAll > 0f
            // Kick and snare are told apart by spectral balance at the detected
            // frame: a snare's noise reaches 1.2–6 kHz strongly relative to its
            // low end; a kick (even with a beater click or a hi-hat) does not.
            val crackRatio = lastCrackFlux / (lastKickFlux + 1e-4f)
            p.kickOnset = sKick > 0f && crackRatio < CRACK_RATIO
            p.snareOnset = sSnare > 0f && crackRatio >= CRACK_RATIO
            // A snare also excites the top octaves; count a cymbal hit only on its own.
            // A kick's beater click also reaches the top octaves, but weakly relative
            // to its low end; a hi-hat on the same beat is still counted.
            p.cymbalOnset = sCymbal > 0f && !p.snareOnset && lastCymbalFlux >= CYMBAL_RATIO * lastKickFlux
            kickEnv = envelope(kickEnv, sKick)
            snareEnv = envelope(snareEnv, sSnare)
            cymbalEnv = envelope(cymbalEnv, if (p.cymbalOnset) sCymbal else 0f)
            p.kick = kickEnv; p.snare = snareEnv; p.cymbal = cymbalEnv
            emit(p)
        }
        lastKickFlux = kickNow
        lastCrackFlux = crackNow
        lastCymbalFlux = cymbalNow
        val t = pending
        pending = current
        current = t
        hasPending = true
    }

    private fun envelope(env: Float, strength: Float): Float {
        val decayed = env * envelopeDecay
        return if (strength > 0f) max(decayed, (0.45f + strength).coerceAtMost(1f)) else decayed
    }

    /** Causal median-filter harmonic/percussive separation with soft masks. */
    private fun separate() {
        val slot = history[historyIndex]
        for (k in 0..maxBin) slot[k] = mag[k]
        historyIndex = (historyIndex + 1) % TIME_MEDIAN
        if (historyCount < TIME_MEDIAN) historyCount++
        val half = FREQ_MEDIAN / 2
        for (k in 0..maxBin) {
            for (t in 0 until historyCount) scratch[t] = history[t][k]
            val h = median(scratch, historyCount)
            val lo = max(0, k - half)
            val hi = min(maxBin, k + half)
            var n = 0
            for (j in lo..hi) scratch[n++] = mag[j]
            val p = median(scratch, n)
            val h2 = h * h
            val p2 = p * p
            val total = h2 + p2 + 1e-12f
            harm[k] = mag[k] * (h2 / total)
            perc[k] = mag[k] * (p2 / total)
            logMag[k] = ln(1f + LOG_GAIN * mag[k])
            logPerc[k] = ln(1f + LOG_GAIN * perc[k])
        }
    }

    private fun levelAndDynamics(f: AnalysisFrame) {
        val ms = if (hopCount > 0) hopSumSq / hopCount else 0.0
        val peak = hopPeak
        hopSumSq = 0.0; hopPeak = 0f; hopCount = 0
        frameCount++
        f.rmsDb = db(ms)
        level400.add(ms)
        f.levelDb = db(level400.mean())
        second.add(ms)
        peaks[peakIndex] = peak
        peakIndex = (peakIndex + 1) % peaks.size
        var maxPeak = 0f
        for (v in peaks) if (v > maxPeak) maxPeak = v
        f.crestDb = if (maxPeak > 0f && second.mean() > 0) (20 * log10(maxPeak) - db(second.mean())).coerceAtLeast(0f) else 0f
        val alpha = max(hopSec / 10f, 1f / frameCount).toDouble()
        longTermMs += (ms - longTermMs) * alpha
        f.longTermDb = db(longTermMs)

        val before = levelHistory[levelHistoryIndex]
        levelHistory[levelHistoryIndex] = f.levelDb
        levelHistoryIndex = (levelHistoryIndex + 1) % levelHistory.size
        val filled = frameCount > levelHistory.size
        f.levelChangeDb = if (filled) f.levelDb - before else 0f
        framesSinceSudden++
        if (filled && abs(f.levelChangeDb) >= 6f && max(f.levelDb, before) > -60f && framesSinceSudden >= frames(1f)) {
            f.suddenChange = true
            framesSinceSudden = 0
        }
        f.quiet = f.levelDb < -45f || (frameCount > frames(3f) && f.levelDb < f.longTermDb - 10f)

        if (f.levelDb > -70f) {
            val b = ((f.levelDb + 70f) / RANGE_STEP).toInt().coerceIn(0, RANGE_BINS - 1)
            rangeHistogram[b]++
            rangeTotal++
        }
        if (frameCount % frames(1f) == 0L && rangeTotal >= frames(3f)) {
            dynamicRange = (percentile(0.95f) - percentile(0.10f)).coerceAtLeast(0f)
        }
        f.dynamicRangeDb = dynamicRange
    }

    private fun percentile(q: Float): Float {
        val target = (rangeTotal * q).toInt()
        var seen = 0
        for (b in 0 until RANGE_BINS) {
            seen += rangeHistogram[b]
            if (seen > target) return -70f + (b + 0.5f) * RANGE_STEP
        }
        return 0f
    }

    private fun spectrumFeatures(f: AnalysisFrame) {
        f.bass = norm(bandDb(mag, bin(20f), bin(250f)), 60f)
        f.mid = norm(bandDb(mag, bin(250f), bin(4_000f)), 60f)
        f.treble = norm(bandDb(mag, bin(4_000f), maxBin), 60f)
        for (b in 0 until AnalysisFrame.SPECTRUM_BANDS) {
            var v = 0f
            for (k in bandLo[b]..bandHi[b]) if (mag[k] > v) v = mag[k]
            f.spectrum[b] = norm(if (v > 0f) 20 * log10(v) else AnalysisFrame.SILENCE_DB, 72f)
        }
        val seg = fftSize / AnalysisFrame.WAVEFORM_POINTS
        for (p in 0 until AnalysisFrame.WAVEFORM_POINTS) {
            var best = 0f
            for (i in p * seg until (p + 1) * seg) if (abs(window[i]) > abs(best)) best = window[i]
            f.waveform[p] = best.coerceIn(-1f, 1f)
        }
        var weighted = 0.0
        var total = 0.0
        for (k in bin(50f)..maxBin) {
            weighted += k * mag[k].toDouble()
            total += mag[k]
        }
        f.centroidHz = if (total > 1e-9) (weighted / total * sampleRate / fftSize).toFloat() else 0f
        var logSum = 0.0
        var linSum = 0.0
        val lo = bin(100f)
        val hi = min(maxBin, bin(8_000f))
        for (k in lo..hi) {
            val p = mag[k].toDouble() * mag[k] + 1e-10
            logSum += ln(p)
            linSum += p
        }
        val n = (hi - lo + 1).toDouble()
        f.flatness = if (linSum > 1e-8 * n) (exp(logSum / n) / (linSum / n)).toFloat().coerceIn(0f, 1f) else 0f

        var hTotal = 0f
        var pTotal = 0f
        for (k in 1..maxBin) {
            hTotal += harm[k] * harm[k]
            pTotal += perc[k] * perc[k]
        }
        f.percussiveness = if (hTotal + pTotal > 1e-10f) pTotal / (hTotal + pTotal) else 0f

        val hLo = bin(80f)
        val hHi = bin(1_200f)
        var hE = 0f
        var pE = 0f
        for (k in hLo..hHi) {
            hE += harm[k] * harm[k]
            pE += perc[k] * perc[k]
        }
        val harmonicDb = db((hE / LEAKAGE).toDouble())
        val ratio = if (hE + pE > 1e-10f) hE / (hE + pE) else 0f
        val stability = exp(-abs(harmonicDb - prevHarmonicDb) / 3f)
        prevHarmonicDb = harmonicDb
        sustainedEma = ema(sustainedEma, ratio * stability * norm(harmonicDb, 60f), 0.4f)
        f.sustained = sustainedEma.coerceIn(0f, 1f)
        vocalEma = ema(vocalEma, norm(bandDb(harm, bin(300f), bin(3_400f)), 60f), 0.1f)
        f.vocalRange = vocalEma
        highEma = ema(highEma, norm(bandDb(perc, bin(7_000f), maxBin), 60f), 0.1f)
        f.highActivity = highEma
    }

    /**
     * Tempo from the autocorrelation of the onset envelope over the last
     * [TEMPO_WINDOW_SEC] seconds, with a broad preference around 120 BPM.
     * Re-estimated once a second; a change is only reported after two
     * consecutive confident estimates agree, and never for a halving or doubling.
     */
    private fun tempo(odf: Float, f: AnalysisFrame) {
        tempoOdf[tempoIndex] = odf
        tempoIndex = (tempoIndex + 1) % tempoOdf.size
        if (tempoFilled < tempoOdf.size) tempoFilled++
        if (--tempoCountdown <= 0) {
            tempoCountdown = frames(1f)
            if (tempoFilled >= frames(4f)) estimateTempo(f)
        }
        f.tempoBpm = confirmedBpm
        f.tempoConfidence = if (confirmedBpm > 0f) confidence else 0f
    }

    private fun estimateTempo(f: AnalysisFrame) {
        val n = tempoFilled
        val start = (tempoIndex - n + tempoOdf.size) % tempoOdf.size
        var mean = 0f
        for (i in 0 until n) mean += tempoOdf[(start + i) % tempoOdf.size]
        mean /= n
        fun at(i: Int) = tempoOdf[(start + i) % tempoOdf.size] - mean
        var r0 = 0f
        for (i in 0 until n) r0 += at(i) * at(i)
        if (r0 <= 1e-9f) return
        r0 /= n
        val lagMin = (60f / (MAX_BPM * hopSec)).toInt().coerceAtLeast(2)
        val lagMax = (60f / (MIN_BPM * hopSec)).roundToInt().coerceAtMost(n / 2)
        if (lagMax <= lagMin + 2) return
        val scores = FloatArray(lagMax + 2)
        var bestLag = -1
        var bestScore = 0f
        var bestR = 0f
        for (lag in lagMin..lagMax + 1) {
            var r = 0f
            for (i in lag until n) r += at(i) * at(i - lag)
            r /= (n - lag)
            val bpm = 60f / (lag * hopSec)
            val octaves = log2(bpm / 120f)
            val score = r * exp(-0.5f * (octaves / 0.9f) * (octaves / 0.9f))
            scores[lag] = score
            if (lag <= lagMax && score > bestScore) {
                bestScore = score
                bestLag = lag
                bestR = r
            }
        }
        if (bestLag <= lagMin || bestScore <= 0f) return
        val a = scores[bestLag - 1]
        val b = scores[bestLag]
        val c = scores[bestLag + 1]
        val denom = a - 2 * b + c
        val shift = if (abs(denom) > 1e-12f) (0.5f * (a - c) / denom).coerceIn(-0.5f, 0.5f) else 0f
        val bpm = 60f / ((bestLag + shift) * hopSec)
        val conf = (bestR / r0).coerceIn(0f, 1f)
        if (conf < MIN_TEMPO_CONFIDENCE) return
        confidence = conf
        when {
            confirmedBpm == 0f -> confirmedBpm = bpm
            abs(bpm - confirmedBpm) / confirmedBpm < 0.04f -> {
                confirmedBpm += (bpm - confirmedBpm) * 0.2f
                candidateCount = 0
            }
            octaveRelated(bpm, confirmedBpm) -> candidateCount = 0
            else -> {
                if (candidateCount > 0 && abs(bpm - candidateBpm) / candidateBpm < 0.04f) {
                    candidateCount++
                } else {
                    candidateBpm = bpm
                    candidateCount = 1
                }
                if (candidateCount >= 2) {
                    confirmedBpm = bpm
                    candidateCount = 0
                    f.tempoChanged = true
                }
            }
        }
    }

    private fun octaveRelated(a: Float, b: Float): Boolean {
        val r = a / b
        return abs(r - 2f) < 0.08f || abs(r - 0.5f) < 0.02f
    }

    private fun flux(now: FloatArray, before: FloatArray, lo: Int, hi: Int): Float {
        val from = lo.coerceIn(0, maxBin)
        val to = hi.coerceIn(from, maxBin)
        var sum = 0f
        for (k in from..to) {
            val d = now[k] - before[k]
            if (d > 0f) sum += d
        }
        return sum / (to - from + 1)
    }

    private fun bandDb(a: FloatArray, lo: Int, hi: Int): Float {
        var e = 0f
        for (k in lo.coerceIn(0, maxBin)..hi.coerceIn(0, maxBin)) e += a[k] * a[k]
        return db((e / LEAKAGE).toDouble())
    }

    private fun ema(prev: Float, x: Float, tauSec: Float) = prev + (x - prev) * (hopSec / tauSec).coerceAtMost(1f)

    private fun bin(hz: Float): Int = (hz * fftSize / sampleRate).roundToInt()

    private fun frames(seconds: Float): Int = max(1, (seconds / hopSec).roundToInt())

    /** Rolling mean of the last [size] values. */
    private class RunningSum(private val size: Int) {
        private val values = DoubleArray(size)
        private var index = 0
        private var count = 0
        private var sum = 0.0
        fun add(v: Double) {
            sum += v - values[index]
            values[index] = v
            index = (index + 1) % size
            if (count < size) count++
        }
        fun mean(): Double = if (count == 0) 0.0 else max(0.0, sum) / count
        fun reset() { values.fill(0.0); index = 0; count = 0; sum = 0.0 }
    }

    /**
     * Peak picking on one onset detection function. A value is an onset when
     * it is a local maximum above an adaptive threshold (running mean plus
     * k times the running mean deviation, plus a fixed noise floor) and far
     * enough from the previous onset. Reports one hop late.
     */
    private inner class OnsetDetector(private val minGapFrames: Int) {
        private var mean = 0f
        private var dev = 0f
        private var prev1 = 0f
        private var prev2 = 0f
        private var thresholdPrev = Float.MAX_VALUE
        private var sinceLast = Int.MAX_VALUE / 2
        private val alpha = (hopSec / 0.5f).coerceAtMost(1f)

        fun reset() {
            mean = 0f; dev = 0f; prev1 = 0f; prev2 = 0f
            thresholdPrev = Float.MAX_VALUE; sinceLast = Int.MAX_VALUE / 2
        }

        /** Returns the strength (0..1] of an onset at the previous frame, or 0. */
        fun step(x: Float, k: Float, floor: Float, audible: Boolean): Float {
            var strength = 0f
            if (prev1 > prev2 && prev1 >= x && prev1 > thresholdPrev && sinceLast >= minGapFrames) {
                strength = ((prev1 - thresholdPrev) / (prev1 + 1e-6f)).coerceIn(0.01f, 1f)
                sinceLast = 0
            }
            thresholdPrev = if (audible) mean + k * dev + floor else Float.MAX_VALUE
            mean += (x - mean) * alpha
            dev += (abs(x - mean) - dev) * alpha
            prev2 = prev1
            prev1 = x
            sinceLast++
            return strength
        }
    }

    private companion object {
        const val TIME_MEDIAN = 9
        const val CRACK_RATIO = 0.08f
        const val CYMBAL_RATIO = 0.05f
        const val FREQ_MEDIAN = 13
        const val LOG_GAIN = 100f

        /** Energy of a full-scale sine summed over its Hann main lobe (1 + 2 × 0.25). */
        const val LEAKAGE = 1.5f
        const val RANGE_STEP = 0.5f
        const val RANGE_BINS = 140
        const val TEMPO_WINDOW_SEC = 8f
        const val MIN_BPM = 60f
        const val MAX_BPM = 200f
        const val MIN_TEMPO_CONFIDENCE = 0.12f

        fun db(meanSquare: Double): Float =
            if (meanSquare <= 1e-10) AnalysisFrame.SILENCE_DB else (10 * log10(meanSquare)).toFloat().coerceAtLeast(AnalysisFrame.SILENCE_DB)

        fun norm(db: Float, range: Float): Float = ((db + range) / range).coerceIn(0f, 1f)

        /** Median of the first [n] values (insertion sort; n is small). */
        fun median(a: FloatArray, n: Int): Float {
            for (i in 1 until n) {
                val v = a[i]
                var j = i - 1
                while (j >= 0 && a[j] > v) {
                    a[j + 1] = a[j]
                    j--
                }
                a[j + 1] = v
            }
            return if (n % 2 == 1) a[n / 2] else 0.5f * (a[n / 2 - 1] + a[n / 2])
        }
    }
}
