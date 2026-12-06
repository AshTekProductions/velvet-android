package app.velvet.resonance.dsp

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * In-place radix-2 FFT of a real signal of length [size] (a power of two),
 * returning magnitudes for bins 0..size/2. Twiddles and the Hann window are
 * precomputed; [magnitudes] allocates nothing.
 */
class RealFft(val size: Int) {
    init {
        require(size >= 16 && size and (size - 1) == 0) { "size must be a power of two >= 16" }
    }

    private val re = FloatArray(size)
    private val im = FloatArray(size)
    private val cosTable = FloatArray(size / 2) { cos(2.0 * PI * it / size).toFloat() }
    private val sinTable = FloatArray(size / 2) { -sin(2.0 * PI * it / size).toFloat() }
    private val bitReversed = IntArray(size).also { table ->
        val bits = Integer.numberOfTrailingZeros(size)
        for (i in 0 until size) table[i] = Integer.reverse(i) ushr (32 - bits)
    }

    /** Hann window, so a full-scale sine of amplitude 1 peaks at about size/4 before [scale]. */
    val window = FloatArray(size) { (0.5 - 0.5 * cos(2.0 * PI * it / size)).toFloat() }

    /** Multiply raw magnitudes by this to get amplitude (a full-scale sine reads 1.0). */
    val scale: Float = 4f / size

    /**
     * Windows [input] (length [size], oldest sample first) and writes the
     * amplitude of each bin (0..size/2) into [out].
     */
    fun magnitudes(input: FloatArray, out: FloatArray) {
        require(input.size >= size && out.size >= size / 2 + 1)
        for (i in 0 until size) {
            val j = bitReversed[i]
            re[j] = input[i] * window[i]
            im[j] = 0f
        }
        var half = 1
        while (half < size) {
            val step = size / (half * 2)
            var start = 0
            while (start < size) {
                var k = 0
                for (j in start until start + half) {
                    val wr = cosTable[k]
                    val wi = sinTable[k]
                    val l = j + half
                    val tr = wr * re[l] - wi * im[l]
                    val ti = wr * im[l] + wi * re[l]
                    re[l] = re[j] - tr
                    im[l] = im[j] - ti
                    re[j] += tr
                    im[j] += ti
                    k += step
                }
                start += half * 2
            }
            half *= 2
        }
        for (k in 0..size / 2) {
            out[k] = kotlin.math.sqrt(re[k] * re[k] + im[k] * im[k]) * scale
        }
    }
}
