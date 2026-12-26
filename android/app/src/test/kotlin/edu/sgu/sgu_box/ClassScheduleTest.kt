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

    @Test fun classroomShortLabelsAndPreClassChip() {
        assertEquals("笃302", compactClassroomLabel("笃行楼302"))
        assertEquals("英405", compactClassroomLabel("英东教学楼405(多媒体)"))
        assertEquals("B301", compactClassroomLabel("南区实验楼B301"))
        assertEquals("1002", compactClassroomLabel("南区实验楼B1002"))
        assertEquals("教204", compactClassroomLabel("教二204"))
        assertEquals("田家炳", compactClassroomLabel("田家炳体育馆"))

        val chip1 = formatPreClassChip("笃行楼302", 15 * MINUTE)
        assertEquals("302·15m", chip1)
        assertTrue(chip1.length <= 7)

        val chip1Near = formatPreClassChip("笃行楼302", 9 * MINUTE)
        assertEquals("笃302·9m", chip1Near)
        assertTrue(chip1Near.length <= 7)

        val chip2 = formatPreClassChip("南区实验楼B301", 12 * MINUTE)
        assertEquals("301·12m", chip2)
        assertTrue(chip2.length <= 7)

        assertEquals("课前5m", formatPreClassChip("", 5 * MINUTE))
        assertEquals("余25m", formatInClassChip(25 * MINUTE))
        assertEquals("余1m", formatInClassChip(10_000L))
        assertEquals("余2h", formatInClassChip(125 * MINUTE))
    }

    @Test fun liveRefreshSchedulePreClassAndInClass() {
        // 课前 20 分钟窗口：关键状态闹钟与视觉刷新点彻底分离，不抢占 Doze 精确配额
        val prePlan = classroomPlan(
            events = listOf(morning),
            now = 460 * MINUTE,
            mute = false,
            notify = true,
            leadMinutes = 20,
            keepBreak = false,
            liveRefresh = true,
            keepLiveInClass = true,
        )
        assertTrue(prePlan.showReminder)
        assertEquals(460 * MINUTE, prePlan.windowStartMs)
        assertEquals(listOf(morning.startMs, morning.endMs), prePlan.wakeups)
        assertEquals(listOf(465 * MINUTE), prePlan.visualWakeups)

        // 上课中 keepLiveInClass=true 时仅视觉通道含进度刷新点；关闭时 visualWakeups 为空
        val inClassLive = classroomPlan(
            events = listOf(morning),
            now = 481 * MINUTE,
            mute = false,
            notify = true,
            leadMinutes = 10,
            keepBreak = false,
            liveRefresh = true,
            keepLiveInClass = true,
        )
        assertEquals(listOf(morning.endMs), inClassLive.wakeups)
        assertTrue(inClassLive.visualWakeups.single() in (482 * MINUTE) until morning.endMs)

        val inClassDowngraded = classroomPlan(
            events = listOf(morning),
            now = 481 * MINUTE,
            mute = false,
            notify = true,
            leadMinutes = 10,
            keepBreak = false,
            liveRefresh = true,
            keepLiveInClass = false,
        )
        assertEquals(listOf(morning.endMs), inClassDowngraded.wakeups)
        assertTrue(inClassDowngraded.visualWakeups.isEmpty())
    }

    @Test fun sanitizeNotificationRouteValidation() {
        assertEquals("/timetable", sanitizeNotificationRoute("/timetable"))
        assertEquals("/laundry", sanitizeNotificationRoute("/laundry"))
        assertEquals("/laundry?highlightSn=113257", sanitizeNotificationRoute("/laundry?highlightSn=113257"))
        assertNull(sanitizeNotificationRoute("/chaoxing?url=https://evil.test"))
        assertNull(sanitizeNotificationRoute("/laundry?highlightSn=1234567890123"))
        assertNull(sanitizeNotificationRoute("/laundry?highlightSn=١٢٣"))
        assertNull(sanitizeNotificationRoute("/laundry?highlightSn="))
        assertNull(sanitizeNotificationRoute(null))
    }
}
