package app.velvet.resonance

import androidx.media3.common.C
import androidx.media3.common.Timeline
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import app.velvet.resonance.dsp.Equaliser
import app.velvet.resonance.dsp.MusicAnalyser
import java.nio.ByteBuffer

/**
 * The one audio processor Resonance adds to ExoPlayer's sink:
 *
 *   decoder → [analysis → equaliser] → AudioTrack (player volume / Silent Resonance) → output
 *
 * Analysis reads the decoded signal before the equaliser, and muting is the
 * player's own volume applied by the AudioTrack afterwards, so Silent
 * Resonance never stops the analysis or the timeline, and never touches the
 * phone's media volume. Handles 16-bit and float PCM; anything else passes
 * through untouched (processor inactive).
 *
 * Runs on ExoPlayer's playback thread. Allocates only when a larger buffer
 * than any before arrives.
 */
@UnstableApi
class ResonanceProcessor(private val hub: AnalysisHub = AnalysisHub.shared) : BaseAudioProcessor() {
    private var analyser: MusicAnalyser? = null
    private val equaliser = Equaliser()
    private var equaliserVersion = -1
    private var samples = FloatArray(0)
    private var mono = FloatArray(0)
    private var itemDurationUs = C.TIME_UNSET
    private var itemPositionUs = 0L
    private var framesSinceFlush = 0L

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        val encoding = inputAudioFormat.encoding
        if (encoding != C.ENCODING_PCM_16BIT && encoding != C.ENCODING_PCM_FLOAT) return AudioFormat.NOT_SET
        if (inputAudioFormat.channelCount <= 0 || inputAudioFormat.sampleRate <= 0) return AudioFormat.NOT_SET
        return inputAudioFormat
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        val format = inputAudioFormat
        if (analyser?.sampleRate != format.sampleRate) analyser = MusicAnalyser(format.sampleRate)
        equaliserVersion = -1
        equaliser.resetState()
        val (mediaId, durationUs) = itemOf(streamMetadata)
        itemDurationUs = durationUs
        itemPositionUs = streamMetadata.positionOffsetUs.coerceAtLeast(0)
        framesSinceFlush = 0
        // A flush is a seek or a new stream: every earlier frame is obsolete.
        hub.discardExcept(null)
        analyser?.reset(itemPositionUs, mediaId)
    }

    override fun onReset() {
        analyser = null
        samples = FloatArray(0)
        mono = FloatArray(0)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val format = inputAudioFormat
        val channels = format.channelCount
        val float = format.encoding == C.ENCODING_PCM_FLOAT
        val bytesPerSample = if (float) 4 else 2
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val sampleCount = remaining / bytesPerSample
        val frameCount = sampleCount / channels
        if (samples.size < sampleCount) samples = FloatArray(sampleCount)
        if (mono.size < frameCount) mono = FloatArray(frameCount)

        val start = inputBuffer.position()
        if (float) {
            for (i in 0 until sampleCount) samples[i] = inputBuffer.getFloat(start + i * 4)
        } else {
            for (i in 0 until sampleCount) samples[i] = inputBuffer.getShort(start + i * 2) / 32768f
        }
        inputBuffer.position(start + sampleCount * bytesPerSample)

        analyse(channels, frameCount, format.sampleRate)

        val settingsVersion = hub.equaliserVersion
        if (settingsVersion != equaliserVersion) {
            equaliserVersion = settingsVersion
            equaliser.configure(format.sampleRate, channels, hub.equaliser)
        }
        equaliser.process(samples, sampleCount)

        val out = replaceOutputBuffer(sampleCount * bytesPerSample)
        if (float) {
            for (i in 0 until sampleCount) out.putFloat(samples[i])
        } else {
            for (i in 0 until sampleCount) {
                val v = (samples[i] * 32768f).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                out.putShort(v.toShort())
            }
        }
        out.flip()
    }

    private fun analyse(channels: Int, frameCount: Int, sampleRate: Int) {
        val a = analyser ?: return
        a.sensitivity = hub.sensitivity
        var i = 0
        for (f in 0 until frameCount) {
            var sum = 0f
            for (c in 0 until channels) sum += samples[i++]
            mono[f] = sum / channels
        }
        // Gapless transition without a flush: the stream ran past the item's
        // end. Restart the analysis on the next item so no frame is mislabelled.
        var offset = 0
        val duration = itemDurationUs
        if (duration != C.TIME_UNSET && duration > 0) {
            val endFrame = ((duration - itemPositionUs) * sampleRate / 1_000_000L) - framesSinceFlush
            if (endFrame in 0 until frameCount) {
                a.push(mono, endFrame.toInt(), hub::commit)
                offset = endFrame.toInt()
                val next = hub.upcoming
                itemDurationUs = next?.durationUs ?: C.TIME_UNSET
                itemPositionUs = 0
                framesSinceFlush = -offset.toLong()
                // The previous item's frames stay until it has been heard; they are
                // labelled with its id, so they are never shown for the new item.
                a.reset(0, next?.mediaId)
            }
        }
        if (offset > 0) System.arraycopy(mono, offset, mono, 0, frameCount - offset)
        a.push(mono, frameCount - offset, hub::commit)
        framesSinceFlush += frameCount
    }

    private fun itemOf(meta: AudioProcessor.StreamMetadata): Pair<String?, Long> {
        val uid = meta.periodUid ?: return null to C.TIME_UNSET
        val timeline = meta.timeline
        if (timeline.isEmpty) return null to C.TIME_UNSET
        return try {
            val period = timeline.getPeriodByUid(uid, Timeline.Period())
            val window = timeline.getWindow(period.windowIndex, Timeline.Window())
            window.mediaItem.mediaId to window.durationUs
        } catch (_: RuntimeException) {
            null to C.TIME_UNSET
        }
    }
}
