package edu.sgu.sgu_box

import org.junit.Assert.*
import org.junit.Test
import java.util.Calendar

class TodayTimetableWidgetTest {
    @Test
    fun semesterBreakDoesNotRepeatFirstOrLastWeek() {
        val course = WidgetCourse("1", "数学", "", 1, 1, 2, 1, 25)
        for (day in listOf(WidgetDate(2027, 2, 22), WidgetDate(2027, 8, 30))) {
            val snap = TodayTimetableWidgetData.buildSnapshot(
                listOf(course), true, "2027-03-01", day, 1, 7 * 60,
            )
            assertTrue(snap.displayedCourses.isEmpty())
            assertEquals(0, snap.totalTodayCount)
        }
    }

    @Test
    fun semesterCalendarAndWeekComputationMatchesFlutterRules() {
        // 2026 年 9 月第 1 个周一为 2026-09-07
        assertEquals(WidgetDate(2026, 9, 7), TodayTimetableWidgetData.defaultSemesterStart(WidgetDate(2026, 12, 26)))
        assertEquals(WidgetDate(2025, 9, 1), TodayTimetableWidgetData.defaultSemesterStart(WidgetDate(2026, 1, 10)))
        assertEquals(WidgetDate(2026, 3, 2), TodayTimetableWidgetData.defaultSemesterStart(WidgetDate(2026, 4, 15)))

        val parsed = TodayTimetableWidgetData.parseSemesterStartDate("2026-09-07T00:00:00.000")
        assertEquals(WidgetDate(2026, 9, 7), parsed)
        assertNull(TodayTimetableWidgetData.parseSemesterStartDate("invalid"))

        // 2026-12-26 距离 2026-09-07 为 110 天 -> 110 / 7 + 1 = 第 16 周
        assertEquals(16, TodayTimetableWidgetData.computeWeekNumber(WidgetDate(2026, 9, 7), WidgetDate(2026, 12, 26)))
        // 开学前归为第 1 周，超过 25 周上限收敛到 25
        assertEquals(1, TodayTimetableWidgetData.computeWeekNumber(WidgetDate(2026, 9, 7), WidgetDate(2026, 9, 1)))
        assertEquals(25, TodayTimetableWidgetData.computeWeekNumber(WidgetDate(2026, 9, 7), WidgetDate(2027, 6, 1)))

        assertEquals(7, TodayTimetableWidgetData.calendarDayToIsoWeekday(Calendar.SUNDAY))
        assertEquals(1, TodayTimetableWidgetData.calendarDayToIsoWeekday(Calendar.MONDAY))
        assertEquals(6, TodayTimetableWidgetData.calendarDayToIsoWeekday(Calendar.SATURDAY))
    }

    @Test
    fun snapshotFiltersOngoingUpcomingParityAndOverflowCorrectly() {
        val courses = listOf(
            WidgetCourse("c1", "高等数学", "笃行楼302", weekday = 3, startSection = 1, endSection = 2, startWeek = 1, endWeek = 16, parity = "all", colorIndex = 0),
            WidgetCourse("c2", "数据结构", "英东信息楼401", weekday = 3, startSection = 3, endSection = 4, startWeek = 1, endWeek = 16, parity = "even", colorIndex = 1),
            WidgetCourse("c3", "单周实验课", "实验楼B208", weekday = 3, startSection = 3, endSection = 4, startWeek = 1, endWeek = 16, parity = "odd", colorIndex = 2),
            WidgetCourse("c4", "大学英语", "外语楼205", weekday = 3, startSection = 5, endSection = 6, startWeek = 1, endWeek = 16, parity = "all", colorIndex = 3),
            WidgetCourse("c5", "形势与政策", "大礼堂101", weekday = 3, startSection = 7, endSection = 8, startWeek = 1, endWeek = 16, parity = "all", colorIndex = 4),
            WidgetCourse("c6", "晚间选修", "", weekday = 3, startSection = 9, endSection = 10, startWeek = 1, endWeek = 16, parity = "all", colorIndex = 5),
            WidgetCourse("c7", "周四课程", "教一101", weekday = 4, startSection = 1, endSection = 2, startWeek = 1, endWeek = 16, parity = "all", colorIndex = 6),
        )

        // 2026-12-23 为第 16 周（双周）周三，当前 10:15（第 3-4 节正在上，第 1-2 节已结束，单周课被排除）
        val snap3 = TodayTimetableWidgetData.buildSnapshot(
            courses = courses,
            hasSavedCourses = true,
            semesterStartRaw = "2026-09-07T00:00:00.000",
            nowDate = WidgetDate(2026, 12, 23),
            nowIsoWeekday = 3,
            nowMinuteOfDay = 10 * 60 + 15,
            maxItems = 3,
        )
        assertEquals(16, snap3.weekNumber)
        assertEquals(5, snap3.totalTodayCount) // c1, c2, c4, c5, c6
        assertEquals(4, snap3.totalRemainingCount) // c2, c4, c5, c6
        assertEquals("第 16 周 · 周三 · 余4节", snap3.headerSubtitle)
        assertEquals(3, snap3.displayedCourses.size)
        assertEquals("数据结构", snap3.displayedCourses[0].name)
        assertTrue(snap3.displayedCourses[0].isOngoing)
        assertEquals("上课中", snap3.displayedCourses[0].badgeText)
        assertEquals("10:00-11:40", snap3.displayedCourses[0].timeRangeText)
        assertEquals("英东信息楼401 · 第3-4节", snap3.displayedCourses[0].metaText)

        // maxItems=4 时显示全部 4 节且无溢出尾标；且无教室时只显示节次
        val snap4 = TodayTimetableWidgetData.buildSnapshot(
            courses = courses,
            hasSavedCourses = true,
            semesterStartRaw = "2026-09-07T00:00:00.000",
            nowDate = WidgetDate(2026, 12, 23),
            nowIsoWeekday = 3,
            nowMinuteOfDay = 10 * 60 + 15,
            maxItems = 4,
        )
        assertEquals("第 16 周 · 周三", snap4.headerSubtitle)
        assertEquals(4, snap4.displayedCourses.size)
        assertEquals("第9-10节", snap4.displayedCourses[3].metaText)

        // 09:45 距离 10:00 开课还有 15 分钟 -> 显示 "15分后"
        val soonSnap = TodayTimetableWidgetData.buildSnapshot(
            courses = courses,
            hasSavedCourses = true,
            semesterStartRaw = "2026-09-07T00:00:00.000",
            nowDate = WidgetDate(2026, 12, 23),
            nowIsoWeekday = 3,
            nowMinuteOfDay = 9 * 60 + 45,
            maxItems = 3,
        )
        assertFalse(soonSnap.displayedCourses[0].isOngoing)
        assertEquals("15分后", soonSnap.displayedCourses[0].badgeText)
    }

    @Test
    fun emptyStatesDistinguishNoClassAllFinishedAndUnsaved() {
        val sample = listOf(
            WidgetCourse("c1", "高等数学", "笃行楼302", weekday = 6, startSection = 1, endSection = 2, startWeek = 1, endWeek = 16),
        )

        // 当日有课但已全部下课（22:00）
        val finished = TodayTimetableWidgetData.buildSnapshot(
            courses = sample,
            hasSavedCourses = true,
            semesterStartRaw = "2026-09-07T00:00:00.000",
            nowDate = WidgetDate(2026, 12, 26),
            nowIsoWeekday = 6,
            nowMinuteOfDay = 22 * 60,
        )
        assertTrue(finished.displayedCourses.isEmpty())
        assertEquals("第 16 周 · 周六", finished.headerSubtitle)
        assertEquals("今日课程已全部结束", finished.emptyTitle)
        assertEquals("今日共 1 节课 · 好好休息", finished.emptySubtitle)

        // 当日无课
        val freeDay = TodayTimetableWidgetData.buildSnapshot(
            courses = sample,
            hasSavedCourses = true,
            semesterStartRaw = "2026-09-07T00:00:00.000",
            nowDate = WidgetDate(2026, 12, 27),
            nowIsoWeekday = 7,
            nowMinuteOfDay = 9 * 60,
        )
        assertTrue(freeDay.displayedCourses.isEmpty())
        assertEquals("今日无课 · 好好休息", freeDay.emptyTitle)
        assertEquals("点击查看本周完整课表", freeDay.emptySubtitle)

        // 尚未导入课表
        val unsaved = TodayTimetableWidgetData.buildSnapshot(
            courses = emptyList(),
            hasSavedCourses = false,
            semesterStartRaw = null,
            nowDate = WidgetDate(2026, 12, 26),
            nowIsoWeekday = 6,
            nowMinuteOfDay = 9 * 60,
        )
        assertEquals("今日无课 · 好好休息", unsaved.emptyTitle)
        assertEquals("点击打开韶院盒子导入课表", unsaved.emptySubtitle)
    }

    @Test
    fun parseCourseMapClampsInvalidBoundsAndPaletteWrapsSafely() {
        assertNull(TodayTimetableWidgetData.parseCourseMap(mapOf("name" to "   ")))

        val parsed = TodayTimetableWidgetData.parseCourseMap(
            mapOf(
                "id" to "x1",
                "name" to "编译原理",
                "location" to "科技楼202",
                "weekday" to 99,
                "startSection" to 8,
                "endSection" to 2, // 小于 startSection 时应收敛为 >= startSection
                "startWeek" to 10,
                "endWeek" to 4, // 小于 startWeek 时应收敛为 >= startWeek
                "parity" to "odd",
                "colorIndex" to -2,
            ),
        )
        assertNotNull(parsed)
        assertEquals(7, parsed!!.weekday)
        assertEquals(8, parsed.startSection)
        assertEquals(8, parsed.endSection)
        assertEquals(10, parsed.startWeek)
        assertEquals(10, parsed.endWeek)
        assertEquals("odd", parsed.parity)

        assertEquals(
            TodayTimetableWidgetData.LIGHT_BAR_COLORS[5],
            TodayTimetableWidgetData.barColorFor(-2, dark = false),
        )
        assertEquals(
            TodayTimetableWidgetData.DARK_BAR_COLORS[0],
            TodayTimetableWidgetData.barColorFor(7, dark = true),
        )
    }
}
