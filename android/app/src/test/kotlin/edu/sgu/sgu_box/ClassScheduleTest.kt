package edu.sgu.sgu_box

import org.junit.Assert.*
import org.junit.Test

class ClassScheduleTest {
    private fun course(start: Int, end: Int) =
        ClassEvent("课", "教室", "节", start * MINUTE, end * MINUTE)
    private val morning = course(480, 580)
    private val second = course(600, 700)
    private val afternoon = course(880, 980)
    private val day = listOf(morning, second, afternoon)
    private fun at(minute: Int, keep: Boolean = false, skip: Long = 0L) =
        classroomPlan(day, minute * MINUTE, true, true, 10, keep, skipStart = skip)

    @Test fun preClassAndLunch() {
        assertFalse(at(469).showReminder)
        assertTrue(at(470).showReminder)
        assertNull(at(479).muteUntil)
        assertEquals(morning.endMs, at(480).muteUntil)
        assertNull(at(580).muteUntil)
        assertTrue(at(580).showReminder)
        assertEquals(second, at(580).next)
        assertFalse(at(700).showReminder)
        assertEquals(870 * MINUTE, at(700).wakeups.first())
        assertTrue(at(980).wakeups.isEmpty())
        assertFalse(at(980).showReminder)
    }

    @Test fun independentEdgesAndBreaks() {
        assertEquals(listOf(470, 480, 580, 600, 700, 870, 880, 980).map { it * MINUTE }, at(0).wakeups)
        assertEquals(second.endMs, at(590, keep = true).muteUntil)
        assertNull(at(720, keep = true).muteUntil)
        assertNull(at(610, keep = true, skip = second.startMs).muteUntil)
        assertEquals(afternoon.endMs, at(900, skip = second.startMs).muteUntil)
        val muted = classroomPlan(day, 0, true, false, 10, true)
        assertEquals(listOf(480, 700, 880, 980).map { it * MINUTE }, muted.wakeups)
        assertFalse(muted.showReminder)
    }

    @Test fun overlapsAndLateDelivery() {
        val courses = listOf(morning, course(500, 600), second)
        val result = classroomPlan(courses, 581 * MINUTE, true, false, 10, false)
        assertEquals(second.endMs, result.muteUntil)
        assertEquals(listOf(second.endMs), result.wakeups)
        assertNull(classroomPlan(courses, 701 * MINUTE, true, false, 10, false).muteUntil)
    }

    @Test fun pausedDayAndBatchLimit() {
        val nextDays = List(60) { course(480 + it * 1440, 580 + it * 1440) }
        val paused = classroomPlan(nextDays, 510 * MINUTE, true, true, 15, false, 1440 * MINUTE)
        assertNull(paused.current)
        assertNull(paused.muteUntil)
        assertFalse(paused.showReminder)
        assertEquals(24, paused.wakeups.size)
        assertEquals((1440 + 465) * MINUTE, paused.wakeups.first())
        assertTrue(classroomPlan(day, 0, false, false, 10, true).wakeups.isEmpty())
        assertTrue(classroomPlan(emptyList(), 0, true, true, 10, true).wakeups.isEmpty())
    }
}
