package app.velvet.resonance.dsp

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** Immutable equaliser setting: one gain per band of [Equaliser.BANDS_HZ], in dB. */
data class EqualiserSettings(val enabled: Boolean, val gainsDb: List<Float>) {
    init {
        require(gainsDb.size == Equaliser.BANDS_HZ.size) { "expected ${Equaliser.BANDS_HZ.size} gains" }
    }

    /** Gains as applied: clamped, and all zero when switched off. */
    fun effectiveGains(): FloatArray = FloatArray(gainsDb.size) {
        if (enabled) gainsDb[it].coerceIn(-Equaliser.MAX_GAIN_DB, Equaliser.MAX_GAIN_DB) else 0f
    }

    val isFlat: Boolean get() = effectiveGains().all { it == 0f }

    companion object {
        val FLAT = EqualiserSettings(false, List(Equaliser.BANDS_HZ.size) { 0f })
    }
}

/**
 * Six-band equaliser (RBJ biquads): a low shelf, four peaking bands and a
 * high shelf. A negative pre-gain equal to the largest boost keeps the output
 * from clipping. Processes interleaved float samples in place; one filter
 * state per channel. Not thread-safe: call [configure] and [process] from the
 * audio thread.
 */
class Equaliser {
    private var channels = 0
    private var sampleRate = 0
    private val b0 = FloatArray(BANDS); private val b1 = FloatArray(BANDS); private val b2 = FloatArray(BANDS)
    private val a1 = FloatArray(BANDS); private val a2 = FloatArray(BANDS)
    private var z1 = FloatArray(0)
    private var z2 = FloatArray(0)
    private var preGain = 1f
    private var active = BooleanArray(BANDS)
    var isFlat: Boolean = true
        private set

    fun configure(sampleRate: Int, channels: Int, settings: EqualiserSettings) {
        if (sampleRate != this.sampleRate || channels != this.channels) {
            this.sampleRate = sampleRate
            this.channels = channels
            z1 = FloatArray(channels * BANDS)
            z2 = FloatArray(channels * BANDS)
        }
        val gains = settings.effectiveGains()
        isFlat = gains.all { it == 0f }
        preGain = 10f.pow(-max(0f, gains.max()) / 20f)
        for (b in 0 until BANDS) {
            active[b] = gains[b] != 0f && BANDS_HZ[b] < sampleRate / 2f
            if (!active[b]) continue
            design(b, gains[b])
        }
    }

    /** Clears filter memory (after a seek or a new stream). */
    fun resetState() {
        z1.fill(0f)
        z2.fill(0f)
    }

    /** Filters [count] interleaved samples of [data] in place. */
    fun process(data: FloatArray, count: Int) {
        if (isFlat) return
        val ch = channels
        for (i in 0 until count) {
            val c = i % ch
            var x = data[i] * preGain
            for (b in 0 until BANDS) {
                if (!active[b]) continue
                val s = c * BANDS + b
                val y = b0[b] * x + z1[s]
                z1[s] = b1[b] * x - a1[b] * y + z2[s]
                z2[s] = b2[b] * x - a2[b] * y
                x = y
            }
            data[i] = x.coerceIn(-1f, 1f)
        }
    }

    /** Magnitude response in dB at [hz], for tests and the UI curve. */
    fun responseDb(hz: Float): Float {
        var total = 20 * kotlin.math.log10(preGain)
        val w = 2 * PI * hz / sampleRate
        for (b in 0 until BANDS) {
            if (!active[b] || isFlat) continue
            val cw = cos(w); val c2w = cos(2 * w)
            val sw = sin(w); val s2w = sin(2 * w)
            val nr = b0[b] + b1[b] * cw + b2[b] * c2w
            val ni = -(b1[b] * sw + b2[b] * s2w)
            val dr = 1 + a1[b] * cw + a2[b] * c2w
            val di = -(a1[b] * sw + a2[b] * s2w)
            val mag = sqrt((nr * nr + ni * ni) / (dr * dr + di * di))
            total += (20 * kotlin.math.log10(mag)).toFloat()
        }
        return if (isFlat) 0f else total
    }

    private fun design(b: Int, gainDb: Float) {
        val a = 10.0.pow(gainDb / 40.0)
        val w0 = 2 * PI * BANDS_HZ[b] / sampleRate
        val cw = cos(w0)
        val sw = sin(w0)
        val n0: Double; val n1: Double; val n2: Double
        val d0: Double; val d1: Double; val d2: Double
        when (b) {
            0 -> { // low shelf, slope 1
                val alpha = sw / 2 * sqrt(2.0)
                val sa = 2 * sqrt(a) * alpha
                n0 = a * ((a + 1) - (a - 1) * cw + sa)
                n1 = 2 * a * ((a - 1) - (a + 1) * cw)
                n2 = a * ((a + 1) - (a - 1) * cw - sa)
                d0 = (a + 1) + (a - 1) * cw + sa
                d1 = -2 * ((a - 1) + (a + 1) * cw)
                d2 = (a + 1) + (a - 1) * cw - sa
            }
            BANDS - 1 -> { // high shelf, slope 1
                val alpha = sw / 2 * sqrt(2.0)
                val sa = 2 * sqrt(a) * alpha
                n0 = a * ((a + 1) + (a - 1) * cw + sa)
                n1 = -2 * a * ((a - 1) + (a + 1) * cw)
                n2 = a * ((a + 1) + (a - 1) * cw - sa)
                d0 = (a + 1) - (a - 1) * cw + sa
                d1 = 2 * ((a - 1) - (a + 1) * cw)
                d2 = (a + 1) - (a - 1) * cw - sa
            }
            else -> { // peaking
                val alpha = sw / (2 * PEAK_Q)
                n0 = 1 + alpha * a
                n1 = -2 * cw
                n2 = 1 - alpha * a
                d0 = 1 + alpha / a
                d1 = -2 * cw
                d2 = 1 - alpha / a
            }
        }
        b0[b] = (n0 / d0).toFloat(); b1[b] = (n1 / d0).toFloat(); b2[b] = (n2 / d0).toFloat()
        a1[b] = (d1 / d0).toFloat(); a2[b] = (d2 / d0).toFloat()
    }

    companion object {
        /** Low shelf, four peaks, high shelf. */
        val BANDS_HZ = floatArrayOf(60f, 170f, 500f, 1_400f, 4_000f, 12_000f)
        const val BANDS = 6
        const val MAX_GAIN_DB = 12f
        private const val PEAK_Q = 1.0
    }
}
