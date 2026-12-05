package app.velvet.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class ChannelEngineTest {
    // ---- TransitionShaper ----

    @Test fun `instant passes targets straight through`() {
        val s = TransitionShaper(2, TransitionStyle.INSTANT)
        assertArrayEquals(doubleArrayOf(0.9, 0.1), s.advance(doubleArrayOf(0.9, 0.1), 250), 0.0)
    }

    @Test fun `each style bounds the change per tick`() {
        for (style in TransitionStyle.entries.filter { it != TransitionStyle.INSTANT }) {
            val s = TransitionShaper(1, style)
            var previous = 0.0
            var t = 0
            while (t < 20_000) {
                val target = if ((t / 3_000) % 2 == 0) 1.0 else 0.0 // hard square wave
                val level = s.advance(doubleArrayOf(target), 250)[0]
                val bound = maxOf(style.maxRisePerSecond, style.maxFallPerSecond) * 0.25 + 1e-9
                assertTrue("$style jumped ${abs(level - previous)}", abs(level - previous) <= bound)
                previous = level
                t += 250
            }
        }
    }

    @Test fun `a late tick never causes a jump`() {
        val s = TransitionShaper(1, TransitionStyle.SMOOTH)
        val level = s.advance(doubleArrayOf(1.0), 30_000)[0]
        assertTrue(level <= TransitionStyle.SMOOTH.maxRisePerSecond * TransitionShaper.MAX_STEP_MS / 1000.0 + 1e-9)
    }

    @Test fun `smoothing settles on the target`() {
        val s = TransitionShaper(1, TransitionStyle.FLOWING)
        repeat(100) { s.advance(doubleArrayOf(0.6), 250) }
        assertEquals(0.6, s.levels()[0], 0.01)
    }

    @Test fun `limitTo pulls a held level under a lowered cap at once`() {
        val s = TransitionShaper(2, TransitionStyle.FLOWING)
        repeat(100) { s.advance(doubleArrayOf(1.0, 1.0), 250) }
        s.limitTo(doubleArrayOf(0.3, 0.0))
        assertArrayEquals(doubleArrayOf(0.3, 0.0), s.levels(), 1e-9)
    }

    @Test fun `NaN and out of range targets are treated safely`() {
        val s = TransitionShaper(2, TransitionStyle.INSTANT)
        assertArrayEquals(doubleArrayOf(0.0, 1.0), s.advance(doubleArrayOf(Double.NaN, 7.0), 250), 0.0)
    }

    // ---- ChannelChoreography ----

    @Test fun `channel 0 is exactly the session pattern`() {
        val spec = PatternSpec(IntensityStyle.MEDIUM, Waveform.FLUCTUATING, PatternFlow.WAVE, SessionMode.ADAPTIVE, 0.8, 99)
        val c = ChannelChoreography.forChannels(3, 99)
        for (t in 0L..600_000L step 7_919) {
            assertEquals(PatternEngine.levelAt(spec, t), c.levelsAt(spec, t)[0], 0.0)
        }
    }

    @Test fun `choreography is deterministic and defined for any channel count`() {
        for (n in 1..MAX_ACTUATOR_CHANNELS) {
            val a = ChannelChoreography.forChannels(n, 5)
            val b = ChannelChoreography.forChannels(n, 5)
            assertEquals(a.timings, b.timings)
            assertEquals(n, a.timings.size)
            assertEquals(n, a.timings.toSet().size) // no two channels identical
        }
    }

    @Test fun `every channel of every pattern stays in range`() {
        val c = ChannelChoreography.forChannels(4, 77)
        for (style in IntensityStyle.entries) for (wave in Waveform.entries) for (flow in PatternFlow.entries) {
            for (mode in SessionMode.entries) {
                val spec = PatternSpec(style, wave, flow, mode, 1.0, 77)
                var t = 0L
                while (t <= SafetyController.ABSOLUTE_MAX_SESSION_MS) {
                    c.levelsAt(spec, t).forEach { assertTrue("$spec at $t = $it", it in 0.0..1.0) }
                    t += 4_999
                }
            }
        }
    }

    // ---- Non-repetition ----

    /** Lengths (ms) of consecutive "high" stretches of the INTENSE pulse. */
    private fun pulseLengths(seed: Int): List<Long> {
        val spec = PatternSpec(IntensityStyle.HIGH, Waveform.INTENSE, PatternFlow.RISING, SessionMode.ADAPTIVE, 1.0, seed)
        val out = mutableListOf<Long>()
        var high = false
        var since = 0L
        var t = 60_000L // past the build-up
        var previous = PatternEngine.levelAt(spec, t)
        while (t < 180_000L) {
            t += 10
            val v = PatternEngine.levelAt(spec, t)
            val rising = v > previous * 1.3
            val falling = v < previous / 1.3
            if (rising) {
                high = true
                since = t
            } else if (falling && high) {
                out += t - since
                high = false
            }
            previous = v
        }
        return out
    }

    @Test fun `intense pulses vary instead of repeating a fixed on-off rhythm`() {
        val lengths = pulseLengths(4242)
        assertTrue("enough pulses: ${lengths.size}", lengths.size > 40)
        val buckets = lengths.map { it / 50 }.toSet()
        assertTrue("pulse lengths vary: $buckets", buckets.size >= 6)
        val spread = lengths.max() - lengths.min()
        assertTrue("spread $spread ms", spread >= 300)
    }

    @Test fun `sadistic surges move around instead of landing every 40 seconds`() {
        val spec = PatternSpec(IntensityStyle.HIGH, Waveform.STEADY, PatternFlow.RISING, SessionMode.SADISTIC, 0.5, 31)
        val plain = spec.copy(mode = SessionMode.ADAPTIVE)
        val starts = mutableListOf<Long>()
        var inSurge = false
        for (t in 60_000L..600_000L step 100) {
            // After the build-up, sadistic and adaptive differ only by the surge.
            val surge = PatternEngine.levelAt(spec, t) > PatternEngine.levelAt(plain, t) * 1.05
            if (surge && !inSurge) starts += t
            inSurge = surge
        }
        assertTrue("surges found: ${starts.size}", starts.size >= 8)
        val gaps = starts.zipWithNext { a, b -> b - a }
        assertTrue("surge spacing varies: $gaps", gaps.max() - gaps.min() >= 5_000)
    }
}
