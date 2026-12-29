package edu.sgu.sgu_box

import java.util.Calendar
import java.util.TimeZone

internal data class WidgetDate(
    val year: Int,
    val month: Int, // 1..12
    val day: Int,   // 1..31
)

internal data class WidgetSectionTime(
    val section: Int,
    val startText: String,
    val endText: String,
    val startMinOfDay: Int,
    val endMinOfDay: Int,
)

internal data class WidgetCourse(
    val id: String,
    val name: String,
    val location: String,
    val weekday: Int,      // 1=周一 .. 7=周日
    val startSection: Int, // 1..12
    val endSection: Int,   // 1..12
    val startWeek: Int,    // 1..25
    val endWeek: Int,      // 1..25
    val parity: String = "all", // "all" | "odd" | "even"
    val colorIndex: Int = 0,
) {
    fun isActiveInWeek(week: Int): Boolean {
        if (week < startWeek || week > endWeek) return false
        return when (parity) {
            "odd" -> week % 2 != 0
            "even" -> week % 2 == 0
            else -> true
        }
    }
}

internal data class WidgetCourseDisplay(
    val name: String,
    val metaText: String,
    val timeRangeText: String,
    val badgeText: String?,
    val isOngoing: Boolean,
    val colorIndex: Int,
)

internal data class TodayTimetableSnapshot(
    val weekNumber: Int,
    val weekday: Int, // 1..7
    val headerSubtitle: String,
    val displayedCourses: List<WidgetCourseDisplay>,
    val totalTodayCount: Int,
    val totalRemainingCount: Int,
    val emptyTitle: String,
    val emptySubtitle: String,
)

/**
 * 桌面 4×2「今日课表」小组件纯 Kotlin 数据解析与格式化核心。
 * 与 Flutter 端 `TimetableRepository` / `Course` / `SectionTime` / `SemesterCalendar` 完全同源，
 * 不依赖 Android Framework，便于 JVM 单元测试完整覆盖。
 */
internal object TodayTimetableWidgetData {
    const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
    const val KEY_COURSES = "flutter.sgu_box_courses_v1"
    const val KEY_SEMESTER_START = "flutter.sgu_box_semester_start_v1"

    private val ISO_DATE_PREFIX_REGEX = Regex("^(\\d{4})-(\\d{1,2})-(\\d{1,2})")
    private val WEEKDAY_LABELS = arrayOf("", "周一", "周二", "周三", "周四", "周五", "周六", "周日")

    // 与 Flutter 端 AppColors.courseFgPalette / courseDarkFgPalette 保持一致
    val LIGHT_BAR_COLORS = intArrayOf(
        0xFF0055CC.toInt(),
        0xFF0F766E.toInt(),
        0xFF6D28D9.toInt(),
        0xFFB45309.toInt(),
        0xFFBE185D.toInt(),
        0xFF2E7D32.toInt(),
        0xFF0369A1.toInt(),
    )

    val DARK_BAR_COLORS = intArrayOf(
        0xFF60A5FA.toInt(),
        0xFF2DD4BF.toInt(),
        0xFFC084FC.toInt(),
        0xFFFBBF24.toInt(),
        0xFFF472B6.toInt(),
        0xFF4ADE80.toInt(),
        0xFF38BDF8.toInt(),
    )

    // 与 Flutter 端 SectionTime.defaults（韶关学院作息时间 1–12 节）保持完全一致
    val SECTION_TIMES = listOf(
        WidgetSectionTime(1, "08:00", "08:45", 8 * 60 + 0, 8 * 60 + 45),
        WidgetSectionTime(2, "08:55", "09:40", 8 * 60 + 55, 9 * 60 + 40),
        WidgetSectionTime(3, "10:00", "10:45", 10 * 60 + 0, 10 * 60 + 45),
        WidgetSectionTime(4, "10:55", "11:40", 10 * 60 + 55, 11 * 60 + 40),
        WidgetSectionTime(5, "14:40", "15:25", 14 * 60 + 40, 15 * 60 + 25),
        WidgetSectionTime(6, "15:35", "16:20", 15 * 60 + 35, 16 * 60 + 20),
        WidgetSectionTime(7, "16:40", "17:25", 16 * 60 + 40, 17 * 60 + 25),
        WidgetSectionTime(8, "17:25", "18:10", 17 * 60 + 25, 18 * 60 + 10),
        WidgetSectionTime(9, "19:30", "20:15", 19 * 60 + 30, 20 * 60 + 15),
        WidgetSectionTime(10, "20:25", "21:10", 20 * 60 + 25, 21 * 60 + 10),
        WidgetSectionTime(11, "21:20", "22:05", 21 * 60 + 20, 22 * 60 + 5),
        WidgetSectionTime(12, "22:10", "22:55", 22 * 60 + 10, 22 * 60 + 55),
    )

    fun barColorFor(colorIndex: Int, dark: Boolean): Int {
        val palette = if (dark) DARK_BAR_COLORS else LIGHT_BAR_COLORS
        val safeIdx = ((colorIndex % palette.size) + palette.size) % palette.size
        return palette[safeIdx]
    }

    fun parseCourseMap(raw: Map<String, Any?>): WidgetCourse? {
        val name = (raw["name"] as? String)?.trim().orEmpty()
        if (name.isEmpty()) return null
        val weekday = ((raw["weekday"] as? Number)?.toInt() ?: 1).coerceIn(1, 7)
        val startSection = ((raw["startSection"] as? Number)?.toInt() ?: 1).coerceIn(1, 12)
        val endSection = ((raw["endSection"] as? Number)?.toInt() ?: startSection).coerceIn(startSection, 12)
        val startWeek = ((raw["startWeek"] as? Number)?.toInt() ?: 1).coerceIn(1, 25)
        val endWeek = ((raw["endWeek"] as? Number)?.toInt() ?: 16).coerceIn(startWeek, 25)
        val parity = when ((raw["parity"] as? String)?.trim()) {
            "odd" -> "odd"
            "even" -> "even"
            else -> "all"
        }
        val colorIndex = (raw["colorIndex"] as? Number)?.toInt() ?: 0
        val location = (raw["location"] as? String)?.trim().orEmpty()
        val id = (raw["id"] as? String)?.trim().orEmpty()
        return WidgetCourse(
            id = id,
            name = name,
            location = location,
            weekday = weekday,
            startSection = startSection,
            endSection = endSection,
            startWeek = startWeek,
            endWeek = endWeek,
            parity = parity,
            colorIndex = colorIndex,
        )
    }

    fun parseSemesterStartDate(raw: String?): WidgetDate? {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty()) return null
        val match = ISO_DATE_PREFIX_REGEX.find(trimmed) ?: return null
        val year = match.groupValues[1].toIntOrNull() ?: return null
        val month = match.groupValues[2].toIntOrNull() ?: return null
        val day = match.groupValues[3].toIntOrNull() ?: return null
        if (year !in 2000..2100 || month !in 1..12 || day !in 1..31) return null
        return WidgetDate(year, month, day)
    }

    fun firstMondayOfMonth(year: Int, month: Int): WidgetDate {
        val cal = utcCalendar(year, month, 1)
        val dow = cal.get(Calendar.DAY_OF_WEEK)
        val isoWeekday = calendarDayToIsoWeekday(dow)
        val offset = (1 - isoWeekday + 7) % 7
        cal.add(Calendar.DAY_OF_MONTH, offset)
        return WidgetDate(
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH),
        )
    }

    /** 与 Flutter 端 SemesterCalendar.defaultSemesterStart 完全对齐。 */
    fun defaultSemesterStart(reference: WidgetDate): WidgetDate {
        return when {
            reference.month >= 8 -> firstMondayOfMonth(reference.year, 9)
            reference.month == 1 -> firstMondayOfMonth(reference.year - 1, 9)
            else -> firstMondayOfMonth(reference.year, 3)
        }
    }

    /** 使用 UTC 日历计算整天数差，彻底避免夏令时偏移。 */
    fun computeWeekNumber(semesterStart: WidgetDate, targetDate: WidgetDate): Int =
        weekForDate(semesterStart, targetDate).coerceIn(1, 25)

    private fun weekForDate(semesterStart: WidgetDate, targetDate: WidgetDate): Int {
        val startMs = utcCalendar(semesterStart.year, semesterStart.month, semesterStart.day).timeInMillis
        val targetMs = utcCalendar(targetDate.year, targetDate.month, targetDate.day).timeInMillis
        val diffDays = ((targetMs - startMs) / 86_400_000L).toInt()
        return if (diffDays < 0) 0 else diffDays / 7 + 1
    }

    fun calendarDayToIsoWeekday(calendarDayOfWeek: Int): Int =
        if (calendarDayOfWeek == Calendar.SUNDAY) 7 else calendarDayOfWeek - 1

    fun sectionLabel(startSection: Int, endSection: Int): String {
        val s = startSection.coerceIn(1, 12)
        val e = endSection.coerceIn(s, 12)
        return if (s == e) "第${s}节" else "第${s}-${e}节"
    }

    fun buildSnapshot(
        courses: List<WidgetCourse>,
        hasSavedCourses: Boolean,
        semesterStartRaw: String?,
        nowDate: WidgetDate,
        nowIsoWeekday: Int,
        nowMinuteOfDay: Int,
        maxItems: Int = 3,
    ): TodayTimetableSnapshot {
        val semesterStart = parseSemesterStartDate(semesterStartRaw) ?: defaultSemesterStart(nowDate)
        val week = weekForDate(semesterStart, nowDate)
        val weekNumber = week.coerceIn(1, 25)
        val safeWeekday = nowIsoWeekday.coerceIn(1, 7)
        val dayLabel = WEEKDAY_LABELS[safeWeekday]

        val todayCourses = courses
            .filter { week in 1..25 && it.weekday == safeWeekday && it.isActiveInWeek(week) }
            .sortedWith(compareBy<WidgetCourse> { it.startSection }.thenBy { it.endSection })

        val remaining = todayCourses.filter { course ->
            val endSec = SECTION_TIMES[(course.endSection - 1).coerceIn(0, SECTION_TIMES.lastIndex)]
            nowMinuteOfDay < endSec.endMinOfDay
        }

        val limit = maxItems.coerceIn(1, 4)
        val displayed = remaining.take(limit).map { course ->
            val startSec = SECTION_TIMES[(course.startSection - 1).coerceIn(0, SECTION_TIMES.lastIndex)]
            val endSec = SECTION_TIMES[(course.endSection - 1).coerceIn(course.startSection - 1, SECTION_TIMES.lastIndex)]
            val isOngoing = nowMinuteOfDay in startSec.startMinOfDay until endSec.endMinOfDay
            val minsUntilStart = startSec.startMinOfDay - nowMinuteOfDay
            val badge = when {
                isOngoing -> "上课中"
                minsUntilStart in 1..30 -> "${minsUntilStart}分后"
                else -> null
            }
            val secText = sectionLabel(course.startSection, course.endSection)
            val meta = if (course.location.isNotBlank()) "${course.location} · $secText" else secText
            WidgetCourseDisplay(
                name = course.name,
                metaText = meta,
                timeRangeText = "${startSec.startText}-${endSec.endText}",
                badgeText = badge,
                isOngoing = isOngoing,
                colorIndex = course.colorIndex,
            )
        }

        val baseSubtitle = when {
            week < 1 -> "尚未开学 · $dayLabel"
            week > 25 -> "学期已结束 · $dayLabel"
            else -> "第 $weekNumber 周 · $dayLabel"
        }
        val headerSubtitle = if (remaining.size > displayed.size) {
            "$baseSubtitle · 余${remaining.size}节"
        } else {
            baseSubtitle
        }

        val (emptyTitle, emptySubtitle) = when {
            todayCourses.isNotEmpty() && remaining.isEmpty() ->
                "今日课程已全部结束" to "今日共 ${todayCourses.size} 节课 · 好好休息"
            !hasSavedCourses ->
                "今日无课 · 好好休息" to "点击打开韶院盒子导入课表"
            else ->
                "今日无课 · 好好休息" to "点击查看本周完整课表"
        }

        return TodayTimetableSnapshot(
            weekNumber = weekNumber,
            weekday = safeWeekday,
            headerSubtitle = headerSubtitle,
            displayedCourses = displayed,
            totalTodayCount = todayCourses.size,
            totalRemainingCount = remaining.size,
            emptyTitle = emptyTitle,
            emptySubtitle = emptySubtitle,
        )
    }

    private fun utcCalendar(year: Int, month: Int, day: Int): Calendar {
        return Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
            clear()
            set(year, month - 1, day, 0, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
    }
}
