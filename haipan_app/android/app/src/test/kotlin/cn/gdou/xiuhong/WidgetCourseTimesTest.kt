package cn.gdou.xiuhong

import org.junit.Assert.*
import org.junit.Test

class WidgetCourseTimesTest {
    @Test
    fun actualTimesDriveOngoingStateAndCountdown() {
        val time = WidgetCourseTimes.fromSnapshot(610, 700, 615, 710)

        assertFalse(time.isOngoing(609))
        assertTrue(time.isOngoing(610))
        assertEquals(90, time.remainingMinutes(610 * 60_000L))
        assertTrue(time.isOngoing(699))
        assertEquals(1, time.remainingMinutes(699 * 60_000L + 59_000L))
        assertFalse(time.isOngoing(700))
        assertTrue(time.hasEnded(700))
        assertEquals(0, time.remainingMinutes(700 * 60_000L))
    }

    @Test
    fun legacySnapshotUsesSectionTimes() {
        val time = WidgetCourseTimes.fromSnapshot(null, null, 615, 710)

        assertFalse(time.isOngoing(610))
        assertTrue(time.isOngoing(615))
        assertTrue(time.isOngoing(700))
        assertFalse(time.hasEnded(700))
        assertEquals(10, time.remainingMinutes(700 * 60_000L))
    }

    @Test
    fun sentinelActualTimesFallBackToSectionTimes() {
        val time = WidgetCourseTimes.fromSnapshot(-1, -1, 615, 710)

        assertFalse(time.isOngoing(610))
        assertTrue(time.isOngoing(615))
        assertTrue(time.hasEnded(710))
        assertEquals(10, time.remainingMinutes(700 * 60_000L))
    }
}
