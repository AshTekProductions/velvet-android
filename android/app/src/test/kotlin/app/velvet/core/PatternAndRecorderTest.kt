package app.velvet.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PatternAndRecorderTest {
    @Test
    fun patternStaysInRangeForEveryCombination() {
        for (style in IntensityStyle.entries) for (wave in Waveform.entries) for (flow in PatternFlow.entries) {
            for (mode in SessionMode.entries) {
                val spec = PatternSpec(style, wave, flow, mode, 1.0, 42)
                var t = 0L
                while (t <= SafetyController.ABSOLUTE_MAX_SESSION_MS) {
                    val level = PatternEngine.levelAt(spec, t)
                    assertTrue("$spec at $t = $level", level in 0.0..1.0)
                    t += 997
                }
            }
        }
    }

    @Test
    fun patternIsDeterministic() {
        val spec = PatternSpec(IntensityStyle.MEDIUM, Waveform.FLUCTUATING, PatternFlow.WAVE, SessionMode.ADAPTIVE, 0.7, 3)
        assertEquals(PatternEngine.levelAt(spec, 61_234), PatternEngine.levelAt(spec, 61_234), 0.0)
    }

    @Test
    fun startingShareSetsTheFirstLevelAndTheBuildReachesTheLimit() {
        val spec = PatternSpec(IntensityStyle.SLOW_BUILD, Waveform.STEADY, PatternFlow.WAVE, SessionMode.ADAPTIVE, 0.4, 1)
        val first = PatternEngine.evaluate(spec, 0)
        assertEquals(0.4, first.buildLevel, 1e-9)
        assertTrue(first.level <= 0.4)
        val built = PatternEngine.evaluate(spec, (PatternEngine.buildSeconds(IntensityStyle.SLOW_BUILD) * 1000).toLong())
        assertEquals(1.0, built.buildLevel, 1e-9)
    }

    @Test
    fun slowBuildStartsGently() {
        val spec = PatternSpec(IntensityStyle.SLOW_BUILD, Waveform.STEADY, PatternFlow.RISING, SessionMode.ADAPTIVE, 0.3, 1)
        assertTrue(PatternEngine.levelAt(spec, 0) < 0.35)
        assertTrue(PatternEngine.levelAt(spec, 60_000) < PatternEngine.evaluate(spec, 240_000).buildLevel)
    }

    @Test
    fun recorderIsBoundedAndAveragesRealSamples() {
        val recorder = ActivityRecorder()
        recorder.record(0, 50)
        recorder.record(500, 30)
        recorder.record(1_000, 80)
        // Far beyond 60 minutes is clamped into the last bucket, never growing memory.
        recorder.record(10 * SafetyController.ABSOLUTE_MAX_SESSION_MS, 10)
        assertEquals(80, recorder.peakPercent)
        val (points, interval) = recorder.downsample(240)
        assertTrue(points.size <= 240)
        assertTrue(interval >= 1000)
    }

    @Test
    fun emptyRecorderProducesNoGraph() {
        val (points, _) = ActivityRecorder().downsample(240)
        assertTrue(points.isEmpty())
        assertEquals(0, ActivityRecorder().averagePercent())
    }

    @Test
    fun downsampleCarriesHeldLevelAcrossGaps() {
        val recorder = ActivityRecorder()
        recorder.record(0, 40)
        recorder.record(3_000, 40)
        val (points, _) = recorder.downsample(240)
        assertEquals(listOf(40, 40, 40, 40), points)
    }
}
