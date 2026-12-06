package app.velvet.core

import app.velvet.testing.FakeDeviceAdapter
import app.velvet.testing.ManualScheduler
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Evidence that every documented branch of the pattern algorithm runs and
 * that each preference measurably changes what is generated. Deterministic:
 * fixed seeds and virtual time, no randomness.
 */
class PatternExecutionTest {
    private fun spec(
        style: IntensityStyle = IntensityStyle.MEDIUM,
        waveform: Waveform = Waveform.FLUCTUATING,
        flow: PatternFlow = PatternFlow.WAVE,
        mode: SessionMode = SessionMode.ADAPTIVE,
        start: Double = 0.6,
        seed: Int = 7,
    ) = PatternSpec(style, waveform, flow, mode, start, seed)

    private fun levels(spec: PatternSpec, fromMs: Long, toMs: Long, stepMs: Long = 250): List<Double> =
        (fromMs..toMs step stepMs).map { PatternEngine.levelAt(spec, it) }

    /** Mean absolute change between 250 ms ticks: how much texture there is. */
    private fun roughness(values: List<Double>): Double = values.zipWithNext { a, b -> abs(b - a) }.average()

    private fun stdDev(values: List<Double>): Double {
        val m = values.average()
        return sqrt(values.sumOf { (it - m) * (it - m) } / values.size)
    }

    @Test fun `each waveform has clearly different texture`() {
        // After the build-up, so only texture and flow differ.
        val from = 200_000L
        val to = 260_000L
        val steady = roughness(levels(spec(waveform = Waveform.STEADY), from, to))
        val fluctuating = roughness(levels(spec(waveform = Waveform.FLUCTUATING), from, to))
        val intense = roughness(levels(spec(waveform = Waveform.INTENSE), from, to))
        assertTrue("steady $steady < fluctuating $fluctuating", steady * 3 < fluctuating)
        assertTrue("fluctuating $fluctuating < intense $intense", fluctuating * 1.5 < intense)
    }

    @Test fun `rising and falling flows move in opposite directions within a cycle`() {
        val rising = spec(waveform = Waveform.STEADY, flow = PatternFlow.RISING)
        val falling = spec(waveform = Waveform.STEADY, flow = PatternFlow.FALLING)
        // Inside one cycle (after the build-up), compare early and late positions.
        val states = (200_000L..320_000L step 250).map { PatternEngine.evaluate(rising, it) }
        val early = states.filter { it.cyclePhase < 0.2 }.map { it.flowFactor }.average()
        val late = states.filter { it.cyclePhase > 0.8 }.map { it.flowFactor }.average()
        assertTrue("rising: early $early < late $late", early + 0.15 < late)
        val fStates = (200_000L..320_000L step 250).map { PatternEngine.evaluate(falling, it) }
        val fEarly = fStates.filter { it.cyclePhase < 0.2 }.map { it.flowFactor }.average()
        val fLate = fStates.filter { it.cyclePhase > 0.8 }.map { it.flowFactor }.average()
        assertTrue("falling: early $fEarly > late $fLate", fEarly > fLate + 0.15)
    }

    @Test fun `styles build up at different speeds`() {
        val at = 60_000L
        val slow = PatternEngine.evaluate(spec(style = IntensityStyle.SLOW_BUILD, start = 0.3), at).buildProgress
        val medium = PatternEngine.evaluate(spec(style = IntensityStyle.MEDIUM, start = 0.3), at).buildProgress
        val high = PatternEngine.evaluate(spec(style = IntensityStyle.HIGH, start = 0.3), at).buildProgress
        assertTrue("slow $slow < medium $medium < high $high", slow < medium && medium < high)
        assertEquals(1.0, high, 1e-9)
    }

    @Test fun `sadistic surges to the limit and adaptive never does`() {
        val sadistic = (0L..300_000L step 250).map { PatternEngine.evaluate(spec(mode = SessionMode.SADISTIC, start = 0.3), it) }
        val adaptive = (0L..300_000L step 250).map { PatternEngine.evaluate(spec(mode = SessionMode.ADAPTIVE, start = 0.3), it) }
        val surges = sadistic.count { it.surge }
        assertTrue("surges ran: $surges ticks", surges > 20)
        assertTrue(sadistic.filter { it.surge }.all { it.level >= 0.9 })
        assertFalse(adaptive.any { it.surge })
    }

    @Test fun `the starting level changes the opening of a session`() {
        val low = levels(spec(start = 0.2), 0, 20_000).average()
        val high = levels(spec(start = 0.8), 0, 20_000).average()
        assertTrue("start 20% → $low, start 80% → $high", high > low * 2.5)
    }

    @Test fun `flow cycles differ in length and depth, so the rhythm never repeats exactly`() {
        val s = spec(waveform = Waveform.STEADY)
        val starts = mutableListOf<Long>()
        var last = -1L
        for (t in 0L..900_000L step 100) {
            val k = PatternEngine.evaluate(s, t).cycleIndex
            if (k != last) {
                starts += t
                last = k
            }
        }
        val lengths = starts.zipWithNext { a, b -> b - a }
        assertTrue("several cycles: $lengths", lengths.size >= 8)
        assertTrue("cycle lengths vary: $lengths", lengths.toSet().size >= lengths.size - 1)
        assertTrue(stdDev(lengths.map { it.toDouble() }) > 3_000)
    }

    @Test fun `different seeds give different sessions with the same preferences`() {
        val a = levels(spec(seed = 1), 0, 120_000)
        val b = levels(spec(seed = 2), 0, 120_000)
        assertTrue(a.zip(b).count { (x, y) -> abs(x - y) > 0.05 } > a.size / 4)
    }

    // ---- Through the real runtime: what the device is actually asked for ----

    private fun runSession(spec: PatternSpec, cap: Double, shares: List<Double>? = null, minutes: Int = 6): FakeDeviceAdapter {
        val scheduler = ManualScheduler()
        val runtime = SessionRuntime(scheduler, { "s" })
        val device = FakeDeviceAdapter()
        device.capabilities = DeviceCapabilities(20, true, true, false, false, ActuatorChannel.numbered(2, 20))
        runtime.attachAdapter(device)
        runtime.onPhoneBattery(80)
        val limits = SessionLimits(60 * 60_000L, cap, null, null, shares)
        val r = runtime.start(StartRequest("t", spec, limits, TransitionStyle.SMOOTH))
        assertTrue(r is StartResult.Started)
        scheduler.advanceBy(minutes * 60_000L)
        return device
    }

    @Test fun `default preferences under the default limit are not pinned flat`() {
        // Defaults: Slow Build, Medium texture, wave, adaptive, start 60%, limit 60%.
        val device = runSession(
            spec(style = IntensityStyle.SLOW_BUILD, start = 0.6),
            cap = 0.6,
        )
        val m1 = device.acceptedFrames.map { it[0] }
        val distinct = m1.toSet()
        assertTrue("distinct levels used: $distinct", distinct.size >= 6)
        assertTrue("never above the limit (12 of 20)", m1.max() <= 12)
        // The share of time spent pinned at the limit is small.
        val atCap = m1.count { it == 12 }.toDouble() / m1.size
        assertTrue("pinned at the limit ${(atCap * 100).toInt()}% of the time", atCap < 0.25)
    }

    @Test fun `a lower motor limit keeps the pattern's shape instead of flattening it`() {
        val device = runSession(spec(style = IntensityStyle.HIGH), cap = 1.0, shares = listOf(1.0, 0.5))
        val m2 = device.acceptedFrames.map { it[1] }
        assertTrue(m2.max() <= 10)
        assertTrue("motor 2 still moves: ${m2.toSet()}", m2.toSet().size >= 5)
    }

    @Test fun `diagnostics record the request and the output of every tick, bounded`() {
        val scheduler = ManualScheduler()
        val runtime = SessionRuntime(scheduler, { "s" })
        val device = FakeDeviceAdapter()
        runtime.attachAdapter(device)
        runtime.onPhoneBattery(80)
        runtime.start(StartRequest("t", spec(), SessionLimits(60 * 60_000L, 0.5, null, null), TransitionStyle.INSTANT))
        scheduler.advanceBy(30 * 60_000L)
        val outputs = runtime.diagnostics.outputs.toList()
        assertEquals(DiagnosticsRecorder.MAX_OUTPUTS, outputs.size)
        assertTrue(runtime.diagnostics.outputs.total > 7_000)
        assertTrue(outputs.all { s -> s.output.all { it <= 50 } && s.requested.all { it <= 50 } })
        assertTrue(runtime.lastPatternState != null)
    }
}
