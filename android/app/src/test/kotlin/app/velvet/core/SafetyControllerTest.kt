package app.velvet.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SafetyControllerTest {
    private val limits = SessionLimits(
        sessionLimitMs = SafetyController.ABSOLUTE_MAX_SESSION_MS,
        intensityCap = 0.6,
        dailyRemainingMs = null,
        breakReminderIntervalMs = null,
    )

    @Test
    fun hardLimitIsSixtyMinutes() {
        assertEquals(3_600_000L, SafetyController.ABSOLUTE_MAX_SESSION_MS)
    }

    @Test
    fun limitsAboveSixtyMinutesAreInvalid() {
        assertFalse(SafetyController.validate(limits.copy(sessionLimitMs = 3_600_001L)))
        assertTrue(SafetyController.validate(limits.copy(sessionLimitMs = 3_600_000L)))
    }

    @Test
    fun invalidCapsAndRemindersAreRejected() {
        assertFalse(SafetyController.validate(limits.copy(intensityCap = 1.01)))
        assertFalse(SafetyController.validate(limits.copy(intensityCap = -0.1)))
        assertFalse(SafetyController.validate(limits.copy(breakReminderIntervalMs = 1000)))
        assertFalse(SafetyController.validate(limits.copy(sessionLimitMs = 1000)))
    }

    @Test
    fun batteryAtExactlyFifteenPercentIsTooLow() {
        assertTrue(SafetyController.isPhoneBatteryTooLow(15))
        assertTrue(SafetyController.isPhoneBatteryTooLow(3))
        assertFalse(SafetyController.isPhoneBatteryTooLow(16))
    }

    @Test
    fun startRefusedAtOrBelowFifteenPercent() {
        assertEquals(StartRefusal.PHONE_BATTERY_LOW, SafetyController.checkStart(limits, 15, true))
        assertEquals(StartRefusal.PHONE_BATTERY_LOW, SafetyController.checkStart(limits, 1, true))
        assertNull(SafetyController.checkStart(limits, 16, true))
    }

    @Test
    fun startRefusedWhenBatteryUnknownOrDeviceNotReady() {
        assertEquals(StartRefusal.PHONE_BATTERY_UNKNOWN, SafetyController.checkStart(limits, null, true))
        assertEquals(StartRefusal.DEVICE_NOT_READY, SafetyController.checkStart(limits, 80, false))
    }

    @Test
    fun dailyAllowanceShortensTheEffectiveLimit() {
        val withDaily = limits.copy(dailyRemainingMs = 10 * 60_000L)
        assertEquals(10 * 60_000L, SafetyController.effectiveLimitMs(withDaily))
        assertEquals(StopReason.DAILY_LIMIT, SafetyController.limitReason(withDaily))
        assertEquals(StopReason.TIME_LIMIT, SafetyController.limitReason(limits))
        assertEquals(StartRefusal.DAILY_LIMIT_REACHED, SafetyController.checkStart(limits.copy(dailyRemainingMs = 0), 80, true))
    }

    @Test
    fun clampNeverExceedsUserCap() {
        // 60% cap on a 20-step device = step 12 at most.
        assertEquals(12, SafetyController.clampLevel(1.0, 0.6, 20))
        assertEquals(12, SafetyController.clampLevel(0.6, 0.6, 20))
        assertEquals(6, SafetyController.clampLevel(0.3, 0.6, 20))
        assertEquals(0, SafetyController.clampLevel(Double.NaN, 0.6, 20))
        assertEquals(0, SafetyController.clampLevel(-1.0, 0.6, 20))
        assertEquals(20, SafetyController.clampLevel(5.0, 1.0, 20))
        assertEquals(0, SafetyController.clampLevel(1.0, 1.0, 0))
    }

    @Test
    fun clampFloorsRatherThanRounds() {
        // 0.58 * 20 = 11.6 -> 11, never 12.
        assertEquals(11, SafetyController.clampLevel(1.0, 0.58, 20))
    }

    @Test
    fun midSessionLimitCanOnlyBeShortened() {
        val current = limits.copy(sessionLimitMs = 20 * 60_000L)
        val longer = SafetyController.mergeMidSession(current, current.copy(sessionLimitMs = 45 * 60_000L))
        assertEquals(20 * 60_000L, longer.sessionLimitMs)
        val shorter = SafetyController.mergeMidSession(current, current.copy(sessionLimitMs = 10 * 60_000L))
        assertEquals(10 * 60_000L, shorter.sessionLimitMs)
    }

    @Test
    fun midSessionMergeIgnoresInvalidRequestsAndKeepsDailyAllowance() {
        val current = limits.copy(dailyRemainingMs = 30 * 60_000L)
        assertEquals(current, SafetyController.mergeMidSession(current, current.copy(sessionLimitMs = 99 * 60_000L)))
        val merged = SafetyController.mergeMidSession(current, current.copy(dailyRemainingMs = 999 * 60_000L, intensityCap = 0.4))
        assertEquals(30 * 60_000L, merged.dailyRemainingMs)
        assertEquals(0.4, merged.intensityCap, 0.0)
    }

    @Test
    fun tickStopsAtExactlySixtyMinutes() {
        assertNull(SafetyController.evaluateTick(3_599_999L, limits, 80))
        assertEquals(StopReason.TIME_LIMIT, SafetyController.evaluateTick(3_600_000L, limits, 80))
    }

    @Test
    fun batteryTakesPriorityOverTimeLimit() {
        assertEquals(StopReason.PHONE_BATTERY_LOW, SafetyController.evaluateTick(3_600_000L, limits, 15))
    }
}
