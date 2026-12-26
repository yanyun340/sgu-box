package edu.sgu.sgu_box

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.Executors

/** Flutter 同步、广播和通知操作共用一个串行队列，避免并发改写勿扰归属。 */
object ClassAutomationManager {
    const val ACTION_TICK = "edu.sgu.sgu_box.ACTION_CLASS_AUTOMATION_TICK"
    const val ACTION_VISUAL_TICK = "edu.sgu.sgu_box.ACTION_CLASS_VISUAL_TICK"
    const val SKIP = "edu.sgu.sgu_box.SKIP_CLASS"
    const val PAUSE = "edu.sgu.sgu_box.PAUSE_DAY"
    const val ACTION_DISMISS_TEST_LIVE = "edu.sgu.sgu_box.DISMISS_TEST_LIVE"
    private const val OWNED = "muted_by_app"
    private const val AUTO = "auto_mute_enabled"
    private const val NOTIFY = "next_class_notify_enabled"
    private const val KEEP_LIVE_IN_CLASS = "keep_live_in_class"
    private const val EVENTS = "events_json"
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    var onChanged: ((Map<String, Any?>) -> Unit)? = null

    fun submit(
        context: Context,
        action: String,
        input: Map<*, *> = emptyMap<Any, Any>(),
        complete: (Map<String, Any?>?) -> Unit = {},
    ) {
        val app = context.applicationContext
        worker.execute {
            val status = runCatching { Schedule(app).run(action, input) }
                .onFailure { android.util.Log.e("ClassAssistant", "课程调度失败", it) }.getOrNull()
            main.post {
                try {
                    if (status != null) onChanged?.invoke(status)
                } finally {
                    complete(status)
                }
            }
        }
    }

    private class Schedule(val app: Context) {
        val prefs: SharedPreferences = app.getSharedPreferences("sgu_box_class_automation", Context.MODE_PRIVATE)
        val manager = app.getSystemService(NotificationManager::class.java)
        val now = System.currentTimeMillis()
        val alarms = ClassAlarms(app)
        val reminder = ClassReminder(app)
        val zone = TimeZone.getDefault()
        val dayEnd = Calendar.getInstance().apply {
            timeInMillis = now
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        private val history = runCatching { JSONArray(prefs.getString("history", "[]")) }
            .getOrDefault(JSONArray())

        private fun record(text: String) {
            history.put(JSONObject().put("at", now).put("message", text))
        }

        private fun save(input: Map<*, *>) {
            val events = JSONArray()
            for (item in input["events"] as List<*>) {
                val row = item as Map<*, *>
                val start = (row["startMs"] as Number).toLong()
                val end = (row["endMs"] as Number).toLong()
                if (end > start) events.put(JSONObject(row))
            }
            val json = events.toString()
            val edit = prefs.edit()
                .putBoolean(AUTO, input["autoMute"] == true)
                .putBoolean(NOTIFY, input["nextClassNotify"] == true)
                .putInt("lead", (input["lead"] as Number).toInt())
                .putBoolean("break", input["keepBreak"] == true)
                .putBoolean("alarmClock", input["alarmClock"] == true)
                .putBoolean(KEEP_LIVE_IN_CLASS, input["keepLiveInClass"] != false)
            if (json != prefs.getString(EVENTS, null)) {
                edit.putString(EVENTS, json)
                record("课表已同步，共 ${events.length()} 个上课时段")
            }
            edit.putString("zone", zone.id).apply()
        }

        private fun load(): List<ClassEvent> {
            val json = runCatching { JSONArray(prefs.getString(EVENTS, "[]")) }
                .getOrElse { record("课表缓存异常，请重新打开应用"); return emptyList() }
            val savedZone = prefs.getString("zone", null)
            val old = if (savedZone != null && savedZone != zone.id) TimeZone.getTimeZone(savedZone) else null
            // 保留当地课表的时、分。修改时区后，即使 Flutter 未运行也可重排。
            fun local(ms: Long): Long {
                if (old == null) return ms
                val wall = ms + old.getOffset(ms)
                return wall - zone.getOffset(wall - zone.getOffset(ms))
            }
            return buildList {
                for (i in 0 until json.length()) {
                    val row = json.optJSONObject(i) ?: continue
                    val start = local(row.optLong("startMs"))
                    val end = local(row.optLong("endMs"))
                    if (end > start) add(ClassEvent(
                        row.optString("title"), row.optString("location"),
                        row.optString("sectionLabel"), start, end,
                    ))
                }
            }.sortedBy { it.startMs }
        }

        private fun applyMute(until: Long?, restoreScheduled: Boolean) {
            val owned = prefs.getBoolean(OWNED, false)
            if (!manager.isNotificationPolicyAccessGranted) return
            val current = manager.currentInterruptionFilter
            val priority = NotificationManager.INTERRUPTION_FILTER_PRIORITY
            val all = NotificationManager.INTERRUPTION_FILTER_ALL
            val changed = owned && current != priority
            if (owned && (until == null || changed || !restoreScheduled)) {
                // API 35+ 的 setInterruptionFilter 只控制本应用的隐式勿扰规则。
                // 旧系统若已由用户改为其他模式，不能强制恢复为响铃。
                if (!changed || Build.VERSION.SDK_INT >= 35) manager.setInterruptionFilter(all)
                val edit = prefs.edit().putBoolean(OWNED, false).remove("saved_interruption_filter")
                if (changed && until != null) edit.putLong("manualUntil", until)
                edit.apply()
                record(if (changed) "已尊重手动勿扰设置" else "已结束课堂勿扰")
            } else if (!owned && until != null && restoreScheduled &&
                current == all && now >= prefs.getLong("manualUntil", 0)) {
                manager.setInterruptionFilter(priority)
                prefs.edit().putBoolean(OWNED, true).apply()
                record("已开启课堂勿扰")
            }
        }

        fun run(action: String, input: Map<*, *>): Map<String, Any?> {
            var testSent: Boolean? = null
            if (action == ACTION_DISMISS_TEST_LIVE) {
                reminder.dismissTestLiveUpdate()
            } else if (action == "sendTestLiveUpdate") {
                testSent = reminder.showTestLiveUpdate()
            }
            if (action == "syncSchedule") save(input)
            val auto = prefs.getBoolean(AUTO, false)
            val notify = prefs.getBoolean(NOTIFY, false)
            val keepLiveInClass = prefs.getBoolean(KEEP_LIVE_IN_CLASS, true)
            val dnd = manager.isNotificationPolicyAccessGranted
            val allowed = reminder.allowed
            val events = if (auto || notify) load() else emptyList()
            var paused = prefs.getLong("pause", 0).takeIf { it > now } ?: 0L
            var skip = prefs.getLong("skip", 0)
            val lead = prefs.getInt("lead", 10)
            val keep = prefs.getBoolean("break", false)
            val liveRefresh = notify && allowed &&
                (reminder.liveUpdateSupported || LiquidIslandStore.isLiquidOverlayActive(app))
            fun makePlan() = classroomPlan(
                events, now, auto && dnd, notify && allowed, lead, keep, paused, skip,
                liveRefresh = liveRefresh,
                keepLiveInClass = keepLiveInClass,
            )
            var plan = makePlan()
            val target = plan.current ?: plan.next
            val requested = (input["start"] as? Number)?.toLong()
            if (action == "resumeToday") {
                paused = 0
                prefs.edit().remove("pause").apply()
                record("已恢复今日助手")
            } else if (target != null && target.startMs == requested && target.startMs < dayEnd) {
                when (action) {
                    PAUSE -> {
                        paused = dayEnd
                        prefs.edit().putLong("pause", paused).apply()
                        record("今日已暂停")
                    }
                    SKIP -> {
                        skip = target.startMs
                        prefs.edit().putLong("skip", skip).apply()
                        record("本节跳过勿扰")
                    }
                }
            }
            if (action == PAUSE || action == SKIP || action == "resumeToday") plan = makePlan()

            val lastWake = prefs.getStringSet("alarms", emptySet()).orEmpty().mapNotNull { it.toLongOrNull() }.minOrNull()
            val delay = now - (lastWake ?: now)
            // 仅关键定时闹钟 ACTION_TICK 才判定调度延迟，排除重启/改时区/测试胶囊与纯视觉刷新误报。
            val delayed = action == ACTION_TICK && delay > MINUTE && (auto || notify)
            if (delayed) {
                record("系统调度晚于计划 ${delay / MINUTE} 分钟，请检查后台活动和自启动权限")
            }
            val force = action != ACTION_TICK && action != ACTION_VISUAL_TICK &&
                action != PAUSE && action != SKIP && action != "refresh" &&
                action != "sendTestLiveUpdate" && action != ACTION_DISMISS_TEST_LIVE
            val result = alarms.reconcile(prefs, plan, force)
            val until = plan.muteUntil
            // 未能安排恢复闹钟时，宁可不启动勿扰。
            val canRestore = until == null || until in result.times
            var failed = result.degraded || !canRestore
            try {
                applyMute(until, canRestore)
            } catch (_: RuntimeException) {
                failed = true
                record("勿扰操作失败，请检查权限")
            }
            val event = plan.current ?: plan.next
            val canSkip = auto && dnd && event != null && event.startMs != skip
            try {
                reminder.show(plan, canSkip, now, lead, keepLiveInClass)
                if (action == "refresh") {
                    reminder.refreshTestLiveUpdateIfActive()
                }
                val shown = if (plan.showReminder) event?.startMs else null
                val key = if (shown != null) "$shown/${plan.current != null}" else ""
                if (key.isNotEmpty() && prefs.getString("shown", null) != key) {
                    record(if (plan.current != null) "已展示上课通知" else "已展示课前提醒")
                }
                prefs.edit().putString("shown", key).apply()
            } catch (_: RuntimeException) {
                failed = true
                record("通知显示失败，请检查通知设置")
            }
            if (failed) record("调度受限，请检查后台权限")
            if (action == Intent.ACTION_BOOT_COMPLETED || action == Intent.ACTION_MY_PACKAGE_REPLACED) {
                if (auto || notify) record("系统重启或应用更新，已重新检查课表")
            }
            val logs = JSONArray()
            val rows = mutableListOf<Map<String, Any>>()
            for (i in maxOf(0, history.length() - 200) until history.length()) {
                val row = history.optJSONObject(i) ?: continue
                val at = row.optLong("at")
                if (at !in (now - 7 * 86400000L)..now) continue
                logs.put(row)
                rows.add(mapOf("at" to at, "message" to row.optString("message")))
            }
            prefs.edit().putString("history", logs.toString()).apply()
            val islandCfg = LiquidIslandStore.loadConfig(app)
            val overlayAllowed = LiquidIslandStore.canDrawOverlays(app)
            return mapOf(
                "exact" to alarms.exact, "dnd" to dnd, "notifications" to allowed,
                "liveUpdateSupported" to reminder.liveUpdateSupported,
                "liveUpdateAllowed" to reminder.liveUpdateAllowed,
                "sdkInt" to Build.VERSION.SDK_INT,
                "keepLiveInClass" to keepLiveInClass,
                "testSent" to testSent,
                "islandMode" to islandCfg.mode.key,
                "islandOffsetX" to islandCfg.offsetXdp,
                "islandOffsetY" to islandCfg.offsetYdp,
                "islandScale" to islandCfg.scalePercent,
                "islandPreview" to islandCfg.previewEnabled,
                "overlayAllowed" to overlayAllowed,
                "failed" to failed, "delayed" to delayed, "paused" to (paused > now),
                "muted" to (dnd && prefs.getBoolean(OWNED, false)),
                "nextWake" to result.times.firstOrNull(), "logs" to rows.reversed(),
                "manufacturer" to Build.MANUFACTURER, "canSkip" to canSkip,
                "title" to event?.title, "location" to event?.location,
                "start" to event?.startMs, "end" to event?.endMs, "inClass" to (plan.current != null),
            )
        }
    }
}
