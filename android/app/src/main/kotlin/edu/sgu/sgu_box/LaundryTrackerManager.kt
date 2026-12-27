package edu.sgu.sgu_box

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors

/** 洗衣机/烘干机本地实时追踪管理器（单线程串行队列，最多 3 台并发，重启自动恢复）。 */
object LaundryTrackerManager {
    const val ACTION_TICK = "edu.sgu.sgu_box.ACTION_LAUNDRY_TICK"
    const val ACTION_EXTEND = "edu.sgu.sgu_box.ACTION_LAUNDRY_EXTEND"
    const val ACTION_STOP = "edu.sgu.sgu_box.ACTION_LAUNDRY_STOP"
    const val EXTRA_TASK_ID = "task_id"

    private const val PREFS_NAME = "sgu_box_laundry_tracker"
    private const val KEY_TASKS = "tasks_json"
    private const val ALARM_REQ_CODE = 4250
    private const val VISUAL_ALARM_REQ_CODE = 4251

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    var onChanged: ((List<Map<String, Any>>) -> Unit)? = null

    data class OpResult(
        val ok: Boolean,
        val errorCode: String? = null,
        val tasks: List<Map<String, Any>> = emptyList(),
    )

    fun submit(
        context: Context,
        action: String,
        input: Map<*, *> = emptyMap<Any, Any>(),
        complete: (OpResult) -> Unit = {},
    ) {
        val app = context.applicationContext
        worker.execute {
            val res = runCatching { Runner(app).run(action, input) }
                .onFailure { android.util.Log.e("LaundryTracker", "洗衣追踪调度失败", it) }
                .getOrElse { OpResult(ok = false, errorCode = "INTERNAL_ERROR") }
            main.post {
                try {
                    if (res.ok) onChanged?.invoke(res.tasks)
                } finally {
                    complete(res)
                }
            }
        }
    }

    private class Runner(val app: Context) {
        val prefs: SharedPreferences = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val reminder = LaundryReminder(app)
        val alarms = app.getSystemService(AlarmManager::class.java)
        val now = System.currentTimeMillis()

        private fun load(): MutableList<LaundryTrackedTask> {
            val arr = runCatching { JSONArray(prefs.getString(KEY_TASKS, "[]")) }
                .getOrDefault(JSONArray())
            val list = mutableListOf<LaundryTrackedTask>()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val id = obj.optString("id")
                if (id.isEmpty()) continue
                list.add(
                    LaundryTrackedTask(
                        id = id,
                        machineSn = obj.optInt("machineSn", 0),
                        kind = obj.optString("kind", "washer"),
                        kindLabel = obj.optString("kindLabel", "洗衣机"),
                        location = obj.optString("location", ""),
                        startMs = obj.optLong("startMs", now),
                        endMs = obj.optLong("endMs", now),
                        readyAlerted = obj.optBoolean("readyAlerted", false),
                        readyUntilMs = obj.optLong("readyUntilMs", 0L),
                        notificationId = obj.optInt(
                            "notificationId",
                            LAUNDRY_NOTIFICATION_SLOTS[i % LAUNDRY_NOTIFICATION_SLOTS.size],
                        ),
                    ),
                )
            }
            return list
        }

        private fun save(tasks: List<LaundryTrackedTask>) {
            val arr = JSONArray()
            for (t in tasks) {
                arr.put(
                    JSONObject()
                        .put("id", t.id)
                        .put("machineSn", t.machineSn)
                        .put("kind", t.kind)
                        .put("kindLabel", t.kindLabel)
                        .put("location", t.location)
                        .put("startMs", t.startMs)
                        .put("endMs", t.endMs)
                        .put("readyAlerted", t.readyAlerted)
                        .put("readyUntilMs", t.readyUntilMs)
                        .put("notificationId", t.notificationId),
                )
            }
            prefs.edit().putString(KEY_TASKS, arr.toString()).apply()
        }

        private fun alarmPendingIntent(
            reqCode: Int = ALARM_REQ_CODE,
            flags: Int = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        ): PendingIntent? {
            val intent = Intent(app, LaundryTrackerReceiver::class.java).setAction(ACTION_TICK)
            return PendingIntent.getBroadcast(app, reqCode, intent, flags)
        }

        private fun scheduleWakeups(criticalWakeupMs: Long?, visualWakeupMs: Long?) {
            val existingCritical = alarmPendingIntent(
                ALARM_REQ_CODE,
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
            )
            if (criticalWakeupMs == null) {
                if (existingCritical != null) alarms.cancel(existingCritical)
            } else {
                val pi = alarmPendingIntent(ALARM_REQ_CODE)
                if (pi != null) {
                    val triggerAt = criticalWakeupMs.coerceAtLeast(now + 1000L)
                    runCatching {
                        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
                        } else {
                            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
                        }
                    }.onFailure {
                        runCatching { alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi) }
                    }
                }
            }

            // 视觉刷新走非 AllowWhileIdle 的普通 RTC 闹钟，不抢占 Doze 精确配额。
            val existingVisual = alarmPendingIntent(
                VISUAL_ALARM_REQ_CODE,
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
            )
            if (visualWakeupMs == null) {
                if (existingVisual != null) alarms.cancel(existingVisual)
            } else {
                val pi = alarmPendingIntent(VISUAL_ALARM_REQ_CODE)
                if (pi != null) {
                    runCatching {
                        alarms.set(AlarmManager.RTC, visualWakeupMs.coerceAtLeast(now + 1000L), pi)
                    }
                }
            }
        }

        fun run(action: String, input: Map<*, *>): OpResult {
            var tasks = load()

            when (action) {
                "start" -> {
                    if (!reminder.allowed) {
                        return OpResult(
                            ok = false,
                            errorCode = "NOTIFICATION_DISABLED",
                            tasks = tasks.map { it.toMap(now) },
                        )
                    }
                    val rawId = (input["id"] as? String)?.trim()
                    val machineSn = (input["machineSn"] as? Number)?.toInt() ?: 0
                    if (isInvalidMachineStart(rawId, machineSn)) {
                        return OpResult(
                            ok = false,
                            errorCode = "INVALID_MACHINE_SN",
                            tasks = tasks.map { it.toMap(now) },
                        )
                    }
                    val kind = (input["kind"] as? String)?.ifBlank { "washer" } ?: "washer"
                    val kindLabel = (input["kindLabel"] as? String)?.ifBlank { "洗衣机" } ?: "洗衣机"
                    val location = (input["location"] as? String).orEmpty()
                    val durationMins = ((input["durationMins"] as? Number)?.toInt() ?: 30).coerceIn(1, 240)
                    val totalMins = ((input["totalMins"] as? Number)?.toInt() ?: durationMins)
                        .coerceAtLeast(durationMins)
                    val id = rawId?.takeIf { it.isNotEmpty() }
                        ?: defaultLaundryTaskId(kind, machineSn, now)

                    val liveRefreshPre = reminder.liveUpdateSupported || LiquidIslandStore.isLiquidOverlayActive(app)
                    // 先清理已过期的旧任务，避免占满 3 台名额
                    val preCheck = reconcileLaundryTasks(tasks, now, liveRefreshPre)
                    for (exp in preCheck.expired) reminder.cancelTask(exp.notificationId)
                    tasks = preCheck.active.toMutableList()

                    val idx = findExistingLaundryTaskIndex(tasks, id, kind, machineSn)
                    if (idx < 0 && tasks.size >= MAX_LAUNDRY_TRACKERS) {
                        return OpResult(
                            ok = false,
                            errorCode = "LIMIT_REACHED",
                            tasks = tasks.map { it.toMap(now) },
                        )
                    }

                    val endMs = now + durationMins * MINUTE
                    val startMs = endMs - totalMins * MINUTE
                    val notifId = if (idx >= 0) tasks[idx].notificationId else allocateLaundryNotificationId(tasks)
                    if (idx >= 0) {
                        reminder.cancelDoneAlert(notifId)
                    }
                    val task = LaundryTrackedTask(
                        id = id,
                        machineSn = machineSn,
                        kind = kind,
                        kindLabel = kindLabel,
                        location = location,
                        startMs = startMs,
                        endMs = endMs,
                        readyAlerted = false,
                        readyUntilMs = 0L,
                        notificationId = notifId,
                    )
                    if (idx >= 0) tasks[idx] = task else tasks.add(task)
                }

                "calibrate" -> {
                    val rawList = input["machines"] as? List<*> ?: emptyList<Any>()
                    val snapshots = mutableListOf<LaundryMachineSnapshot>()
                    for (item in rawList) {
                        val row = item as? Map<*, *> ?: continue
                        val sn = (row["machineSn"] as? Number)?.toInt() ?: continue
                        if (sn <= 0) continue
                        val rowKind = (row["kind"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
                        snapshots.add(
                            LaundryMachineSnapshot(
                                machineSn = sn,
                                isRunning = row["isRunning"] == true,
                                isIdle = row["isIdle"] == true,
                                remainderMins = (row["remainderMins"] as? Number)?.toInt() ?: 0,
                                kind = rowKind,
                            ),
                        )
                    }
                    tasks = calibrateLaundryTasks(tasks, snapshots, now).toMutableList()
                }

                ACTION_EXTEND, "extend" -> {
                    val taskId = input["id"] as? String ?: input[EXTRA_TASK_ID] as? String
                    val addMins = ((input["addMins"] as? Number)?.toInt() ?: 5).coerceIn(1, 60)
                    tasks = tasks.map { task ->
                        if (task.id == taskId) {
                            // 延时回进行中时撤掉之前的完成提醒
                            reminder.cancelDoneAlert(task.notificationId)
                            extendLaundryTask(task, now, addMins * MINUTE)
                        } else {
                            task
                        }
                    }.toMutableList()
                }

                ACTION_STOP, "stop" -> {
                    val taskId = input["id"] as? String ?: input[EXTRA_TASK_ID] as? String
                    val removed = tasks.filter { it.id == taskId }
                    for (t in removed) reminder.cancelTask(t.notificationId)
                    tasks = tasks.filterNot { it.id == taskId }.toMutableList()
                }
            }

            val liveRefresh = reminder.liveUpdateSupported || LiquidIslandStore.isLiquidOverlayActive(app)
            val result = reconcileLaundryTasks(tasks, now, liveRefresh)
            for (exp in result.expired) {
                reminder.cancelTask(exp.notificationId)
            }
            val multiActive = result.active.size > 1
            val multiRunning = result.active.count { !it.isReady(now) } > 1
            val overlayItems = mutableListOf<IslandItem>()
            for (task in result.active) {
                reminder.showTask(task, now, multiRunning = multiRunning, multiActive = multiActive)
                overlayItems.add(
                    reminder.toIslandItem(task, now, multiRunning = multiRunning, multiActive = multiActive),
                )
            }
            LiquidIslandStore.updateLaundryItems(app, overlayItems)
            for (done in result.newlyReady) {
                reminder.alertDone(done)
            }

            save(result.active)
            scheduleWakeups(result.criticalWakeupMs, result.visualWakeupMs)

            return OpResult(
                ok = true,
                tasks = result.active.map { it.toMap(now) },
            )
        }
    }
}
