package app.velvet.echo

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer

/**
 * Echo's processor in its own ExoPlayer's sink. Shares nothing with
 * Resonance, so Silent Resonance and the music volume never affect it.
 * Control values are set from the main thread and read on the playback
 * thread (volatile).
 */
@UnstableApi
class EchoProcessor : BaseAudioProcessor() {
    @Volatile var gainDb: Double = EchoDsp.SILENT_DB
    @Volatile var limiter: Boolean = true
    @Volatile var fadeInMs: Int = 150
    @Volatile private var fadeOutRequest: Int = -1
    @Volatile private var silenceRequested = false
    @Volatile var appliedGain: Double = 0.0
        private set

    private var dsp: EchoDsp? = null
    private var samples = FloatArray(0)

    fun fadeOut(ms: Int) { fadeOutRequest = ms }
    fun silenceNow() { silenceRequested = true }

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        val encoding = inputAudioFormat.encoding
        if (encoding != C.ENCODING_PCM_16BIT && encoding != C.ENCODING_PCM_FLOAT) throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        if (inputAudioFormat.channelCount <= 0 || inputAudioFormat.sampleRate <= 0) throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        return inputAudioFormat
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        val format = inputAudioFormat
        silenceRequested = false
        fadeOutRequest = -1
        dsp = EchoDsp(format.sampleRate, format.channelCount).also {
            it.targetGainDb = gainDb
            it.limiterEnabled = limiter
            it.start(fadeInMs)
        }
    }

    override fun onReset() {
        dsp = null
        samples = FloatArray(0)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val d = dsp ?: return
        val float = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val bytesPerSample = if (float) 4 else 2
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val count = remaining / bytesPerSample
        if (samples.size < count) samples = FloatArray(count)
        val start = inputBuffer.position()
        if (float) {
            for (i in 0 until count) samples[i] = inputBuffer.getFloat(start + i * 4)
        } else {
            for (i in 0 until count) samples[i] = inputBuffer.getShort(start + i * 2) / 32768f
        }
        inputBuffer.position(start + count * bytesPerSample)

        d.targetGainDb = gainDb
        d.limiterEnabled = limiter
        if (silenceRequested) d.silence()
        val fade = fadeOutRequest
        if (fade >= 0) {
            fadeOutRequest = -1
            d.beginFadeOut(fade)
        }
        d.process(samples, count)
        appliedGain = d.appliedGain

        val out = replaceOutputBuffer(count * bytesPerSample)
        if (float) {
            for (i in 0 until count) out.putFloat(samples[i])
        } else {
            for (i in 0 until count) out.putShort((samples[i] * 32767f).toInt().toShort())
        }
        out.flip()
    }
}
