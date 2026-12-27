package edu.sgu.sgu_box

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * Android 4×2「韶院今日课表」桌面小组件。
 * 直接读取 Flutter SharedPreferences 同源课表与学期首日，支持亮/暗色自适应、
 * 课表同步/上下课自动刷新、点击直达课表页及右上角一键刷新。
 */
class TodayTimetableWidgetProvider : AppWidgetProvider() {

    companion object {
        private const val REQ_LAUNCH_TIMETABLE = 4301
        private const val REQ_REFRESH_BASE = 4310
        private val mainHandler = Handler(Looper.getMainLooper())
        private var pendingDeferredRunnable: Runnable? = null

        /** 由课表同步、闹钟触发或系统日期变更调用，立即刷新桌面上所有已添加的小组件实例。 */
        fun requestUpdate(context: Context) {
            val app = context.applicationContext
            runCatching {
                val manager = AppWidgetManager.getInstance(app) ?: return
                val component = ComponentName(app, TodayTimetableWidgetProvider::class.java)
                val ids = manager.getAppWidgetIds(component)
                if (ids.isEmpty()) return
                updateWidgets(app, manager, ids)
            }
        }

        /** 合并延迟刷新：避免 Flutter 通知 syncSchedule 早于 SharedPreferences 落盘时读到旧课表。 */
        fun scheduleDeferredUpdate(context: Context, delayMs: Long = 400L) {
            val app = context.applicationContext
            mainHandler.post {
                pendingDeferredRunnable?.let { mainHandler.removeCallbacks(it) }
                val task = Runnable {
                    pendingDeferredRunnable = null
                    requestUpdate(app)
                }
                pendingDeferredRunnable = task
                mainHandler.postDelayed(task, delayMs.coerceIn(50L, 5_000L))
            }
        }

        private fun JSONObject.optCleanString(key: String): String =
            if (isNull(key)) "" else optString(key, "")

        private fun updateWidgets(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetIds: IntArray,
        ) {
            val prefs = context.getSharedPreferences(
                TodayTimetableWidgetData.FLUTTER_PREFS_NAME,
                Context.MODE_PRIVATE,
            )
            val coursesRaw = prefs.getString(TodayTimetableWidgetData.KEY_COURSES, null)
            val semesterStartRaw = prefs.getString(TodayTimetableWidgetData.KEY_SEMESTER_START, null)
            val courses = parseCoursesJson(coursesRaw)

            val cal = Calendar.getInstance()
            val nowDate = WidgetDate(
                year = cal.get(Calendar.YEAR),
                month = cal.get(Calendar.MONTH) + 1,
                day = cal.get(Calendar.DAY_OF_MONTH),
            )
            val nowIsoWeekday = TodayTimetableWidgetData.calendarDayToIsoWeekday(
                cal.get(Calendar.DAY_OF_WEEK),
            )
            val nowMinuteOfDay = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
            val dark = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                Configuration.UI_MODE_NIGHT_YES

            for (widgetId in appWidgetIds) {
                val options = runCatching { appWidgetManager.getAppWidgetOptions(widgetId) }.getOrNull()
                val minHeightDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0) ?: 0
                val maxItems = if (minHeightDp >= 185) 4 else 3

                val snapshot = TodayTimetableWidgetData.buildSnapshot(
                    courses = courses,
                    hasSavedCourses = !coursesRaw.isNullOrBlank(),
                    semesterStartRaw = semesterStartRaw,
                    nowDate = nowDate,
                    nowIsoWeekday = nowIsoWeekday,
                    nowMinuteOfDay = nowMinuteOfDay,
                    maxItems = maxItems,
                )
                val views = buildRemoteViews(context, widgetId, snapshot, dark)
                runCatching { appWidgetManager.updateAppWidget(widgetId, views) }
            }
        }

        private fun parseCoursesJson(raw: String?): List<WidgetCourse> {
            if (raw.isNullOrBlank()) return emptyList()
            return runCatching {
                val arr = JSONArray(raw)
                buildList {
                    for (i in 0 until arr.length()) {
                        val obj = arr.optJSONObject(i) ?: continue
                        val map = mapOf<String, Any?>(
                            "id" to obj.optCleanString("id"),
                            "name" to obj.optCleanString("name"),
                            "location" to obj.optCleanString("location"),
                            "weekday" to obj.optInt("weekday", 1),
                            "startSection" to obj.optInt("startSection", 1),
                            "endSection" to obj.optInt("endSection", 2),
                            "startWeek" to obj.optInt("startWeek", 1),
                            "endWeek" to obj.optInt("endWeek", 16),
                            "parity" to obj.optCleanString("parity").ifBlank { "all" },
                            "colorIndex" to obj.optInt("colorIndex", 0),
                        )
                        TodayTimetableWidgetData.parseCourseMap(map)?.let { add(it) }
                    }
                }
            }.getOrDefault(emptyList())
        }

        private fun buildRemoteViews(
            context: Context,
            appWidgetId: Int,
            snapshot: TodayTimetableSnapshot,
            dark: Boolean,
        ): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_today_timetable)
            views.setTextViewText(R.id.widget_subtitle, snapshot.headerSubtitle)

            // 点击小组件主体直达 MainActivity 课表页
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP,
                )
                putExtra(MainActivity.EXTRA_ROUTE, "/timetable")
            }
            val launchPi = PendingIntent.getActivity(
                context,
                REQ_LAUNCH_TIMETABLE,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, launchPi)

            // 右上角轻量刷新按钮触发标准 ACTION_APPWIDGET_UPDATE
            val refreshIntent = Intent(context, TodayTimetableWidgetProvider::class.java).apply {
                action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, intArrayOf(appWidgetId))
            }
            val refreshPi = PendingIntent.getBroadcast(
                context,
                REQ_REFRESH_BASE + (appWidgetId and 0x0FFF),
                refreshIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_refresh_btn, refreshPi)

            views.removeAllViews(R.id.widget_courses_container)
            if (snapshot.displayedCourses.isEmpty()) {
                views.setViewVisibility(R.id.widget_courses_container, View.GONE)
                views.setViewVisibility(R.id.widget_empty_container, View.VISIBLE)
                views.setTextViewText(R.id.widget_empty_title, snapshot.emptyTitle)
                views.setTextViewText(R.id.widget_empty_subtitle, snapshot.emptySubtitle)
            } else {
                views.setViewVisibility(R.id.widget_courses_container, View.VISIBLE)
                views.setViewVisibility(R.id.widget_empty_container, View.GONE)
                val liveColor = ContextCompat.getColor(context, R.color.widget_live_accent)
                val accentColor = ContextCompat.getColor(context, R.color.widget_accent)
                val primaryTextColor = ContextCompat.getColor(context, R.color.widget_text_primary)

                for (course in snapshot.displayedCourses) {
                    val row = RemoteViews(context.packageName, R.layout.widget_timetable_row)
                    val barColor = TodayTimetableWidgetData.barColorFor(course.colorIndex, dark)
                    row.setInt(R.id.widget_course_bar, "setColorFilter", barColor)
                    row.setTextViewText(R.id.widget_course_name, course.name)
                    row.setTextViewText(R.id.widget_course_meta, course.metaText)
                    row.setTextViewText(R.id.widget_course_time, course.timeRangeText)
                    row.setTextColor(
                        R.id.widget_course_time,
                        if (course.isOngoing) liveColor else primaryTextColor,
                    )
                    if (course.badgeText != null) {
                        row.setViewVisibility(R.id.widget_course_badge, View.VISIBLE)
                        row.setTextViewText(R.id.widget_course_badge, course.badgeText)
                        row.setTextColor(
                            R.id.widget_course_badge,
                            if (course.isOngoing) liveColor else accentColor,
                        )
                    } else {
                        row.setViewVisibility(R.id.widget_course_badge, View.GONE)
                    }
                    views.addView(R.id.widget_courses_container, row)
                }
            }

            return views
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        updateWidgets(context.applicationContext, appWidgetManager, appWidgetIds)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle?,
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        updateWidgets(context.applicationContext, appWidgetManager, intArrayOf(appWidgetId))
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> requestUpdate(context)
        }
    }
}
