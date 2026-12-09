package edu.sgu.sgu_box

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * 课堂智能助手原生调度器（纯离线，零常驻进程）：
 * 1. 上课自动切换系统勿扰静音，下课自动恢复原先模式；
 * 2. 状态栏 / 锁屏低打扰常驻通知，实时展示当前或下一节课程与教室；
 * 3. 单闹钟链式唤醒（AlarmManager），到课程边界自动刷新状态。
 */
object ClassAutomationManager {
    private const val PREFS_NAME = "sgu_box_class_automation"
    private const val KEY_AUTO_MUTE = "auto_mute_enabled"
    private const val KEY_NEXT_NOTIFY = "next_class_notify_enabled"
    private const val KEY_EVENTS_JSON = "events_json"
    private const val KEY_SAVED_FILTER = "saved_interruption_filter"
    private const val KEY_MUTED_BY_APP = "muted_by_app"

    private const val CHANNEL_ID = "sgu_box_next_class_v1"
    private const val NOTIFY_ID = 4102
    private const val ALARM_REQ_CODE = 4103
    const val ACTION_TICK = "edu.sgu.sgu_box.ACTION_CLASS_AUTOMATION_TICK"

    data class ClassEvent(
        val title: String,
        val location: String,
        val sectionLabel: String,
        val startMs: Long,
        val endMs: Long,
    )

    fun saveAndSync(
        context: Context,
        autoMute: Boolean,
        nextClassNotify: Boolean,
        rawEvents: List<Map<String, Any>>,
    ) {
        val arr = JSONArray()
        for (item in rawEvents) {
            val startMs = (item["startMs"] as? Number)?.toLong() ?: continue
            val endMs = (item["endMs"] as? Number)?.toLong() ?: continue
            if (endMs <= startMs) continue
            arr.put(
                JSONObject().apply {
                    put("title", item["title"]?.toString().orEmpty())
                    put("location", item["location"]?.toString().orEmpty())
                    put("sectionLabel", item["sectionLabel"]?.toString().orEmpty())
                    put("startMs", startMs)
                    put("endMs", endMs)
                }
            )
        }
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit()
            .putBoolean(KEY_AUTO_MUTE, autoMute)
            .putBoolean(KEY_NEXT_NOTIFY, nextClassNotify)
            .putString(KEY_EVENTS_JSON, arr.toString())
            .apply()

        syncAndApply(context)
    }

    fun syncAndApply(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val autoMute = prefs.getBoolean(KEY_AUTO_MUTE, false)
        val nextNotify = prefs.getBoolean(KEY_NEXT_NOTIFY, false)
        val events = loadEvents(prefs.getString(KEY_EVENTS_JSON, "[]"))
        val nowMs = System.currentTimeMillis()

        // 1. 处理上课自动静音 / 下课恢复
        applyAutoMuteState(context, prefs, autoMute, events, nowMs)

        // 2. 处理锁屏/状态栏「下节课常驻通知」
        applyOngoingNotification(context, nextNotify, events, nowMs)

        // 3. 安排下一次边界唤醒闹钟
        if (autoMute || nextNotify) {
            scheduleNextWakeup(context, events, nowMs)
        } else {
            cancelWakeup(context)
        }
    }

    private fun loadEvents(raw: String?): List<ClassEvent> {
        if (raw.isNullOrBlank()) return emptyList()
        val list = mutableListOf<ClassEvent>()
        try {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val startMs = o.optLong("startMs", 0L)
                val endMs = o.optLong("endMs", 0L)
                if (startMs > 0L && endMs > startMs) {
                    list.add(
                        ClassEvent(
                            title = o.optString("title", ""),
                            location = o.optString("location", ""),
                            sectionLabel = o.optString("sectionLabel", ""),
                            startMs = startMs,
                            endMs = endMs,
                        )
                    )
                }
            }
        } catch (_: Exception) {
            // 忽略损坏缓存
        }
        return list.sortedBy { it.startMs }
    }

    private fun applyAutoMuteState(
        context: Context,
        prefs: android.content.SharedPreferences,
        enabled: Boolean,
        events: List<ClassEvent>,
        nowMs: Long,
    ) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val mutedByApp = prefs.getBoolean(KEY_MUTED_BY_APP, false)

        if (!enabled) {
            if (mutedByApp && nm.isNotificationPolicyAccessGranted) {
                restorePreviousFilter(nm, prefs)
            }
            return
        }

        if (!nm.isNotificationPolicyAccessGranted) return

        val inClass = events.any { nowMs in it.startMs until it.endMs }
        if (inClass) {
            if (!mutedByApp) {
                val currentFilter = nm.currentInterruptionFilter
                // 若用户已手动开启更严格静音（如完全静音/仅闹钟），则不放宽其设置
                if (currentFilter != NotificationManager.INTERRUPTION_FILTER_ALL) {
                    return
                }
                try {
                    nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY)
                    prefs.edit()
                        .putInt(KEY_SAVED_FILTER, currentFilter)
                        .putBoolean(KEY_MUTED_BY_APP, true)
                        .apply()
                } catch (_: Exception) {
                }
            }
        } else if (mutedByApp) {
            restorePreviousFilter(nm, prefs)
        }
    }

    private fun restorePreviousFilter(
        nm: NotificationManager,
        prefs: android.content.SharedPreferences,
    ) {
        val prev = prefs.getInt(KEY_SAVED_FILTER, NotificationManager.INTERRUPTION_FILTER_ALL)
        try {
            nm.setInterruptionFilter(prev)
            prefs.edit()
                .putBoolean(KEY_MUTED_BY_APP, false)
                .remove(KEY_SAVED_FILTER)
                .apply()
        } catch (_: Exception) {
        }
    }

    private fun applyOngoingNotification(
        context: Context,
        enabled: Boolean,
        events: List<ClassEvent>,
        nowMs: Long,
    ) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!enabled) {
            nm.cancel(NOTIFY_ID)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) return
        }

        val endOfToday = Calendar.getInstance().apply {
            timeInMillis = nowMs
            set(Calendar.HOUR_OF_DAY, 23)
            set(Calendar.MINUTE, 59)
            set(Calendar.SECOND, 59)
            set(Calendar.MILLISECOND, 999)
        }.timeInMillis

        val todayRemaining = events.filter { it.endMs > nowMs && it.startMs <= endOfToday }
        if (todayRemaining.isEmpty()) {
            nm.cancel(NOTIFY_ID)
            return
        }

        ensureChannel(nm)

        val current = todayRemaining.firstOrNull { nowMs in it.startMs until it.endMs }
        val next = todayRemaining.firstOrNull { it.startMs > nowMs }
        val timeFmt = SimpleDateFormat("HH:mm", Locale.CHINA)

        val title: String
        val body: String
        if (current != null) {
            val loc = if (current.location.isNotBlank()) " · ${current.location}" else ""
            title = "上课中：${current.title}$loc"
            val endStr = timeFmt.format(Date(current.endMs))
            val nextHint = if (next != null) {
                " | 下节 ${timeFmt.format(Date(next.startMs))} ${next.title}"
            } else {
                " | 今日最后一节"
            }
            body = "${current.sectionLabel} · $endStr 下课$nextHint"
        } else {
            val upcoming = next ?: return
            val loc = if (upcoming.location.isNotBlank()) " · ${upcoming.location}" else ""
            title = "下节课：${upcoming.title}$loc"
            val startStr = timeFmt.format(Date(upcoming.startMs))
            val endStr = timeFmt.format(Date(upcoming.endMs))
            val minsLeft = ((upcoming.startMs - nowMs) / 60000L).coerceAtLeast(1L)
            val countdown = if (minsLeft >= 60L) {
                "${minsLeft / 60}小时${minsLeft % 60}分钟后"
            } else {
                "${minsLeft}分钟后"
            }
            body = "${upcoming.sectionLabel} · $startStr-$endStr（$countdown）"
        }

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        val contentPi = PendingIntent.getActivity(context, 4104, launchIntent, piFlags)

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(contentPi)
            .build()

        nm.notify(NOTIFY_ID, notification)
    }

    private fun ensureChannel(nm: NotificationManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val existing = nm.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "下节课常驻提醒",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "在锁屏与状态栏安静展示当前或下节课教室与上课时间"
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                }
                nm.createNotificationChannel(channel)
            }
        }
    }

    private fun scheduleNextWakeup(
        context: Context,
        events: List<ClassEvent>,
        nowMs: Long,
    ) {
        val candidates = mutableListOf<Long>()
        for (ev in events) {
            val pre30 = ev.startMs - 30L * 60_000L
            val pre10 = ev.startMs - 10L * 60_000L
            if (pre30 > nowMs + 5_000L) candidates.add(pre30)
            if (pre10 > nowMs + 5_000L) candidates.add(pre10)
            if (ev.startMs > nowMs + 5_000L) candidates.add(ev.startMs)
            if (ev.endMs > nowMs + 5_000L) candidates.add(ev.endMs)
        }
        val nextTrigger = candidates.minOrNull()
        if (nextTrigger == null) {
            cancelWakeup(context)
            return
        }

        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi = buildAlarmPendingIntent(context)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, nextTrigger, pi)
            } else {
                am.set(AlarmManager.RTC_WAKEUP, nextTrigger, pi)
            }
        } catch (_: Exception) {
        }
    }

    private fun cancelWakeup(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(buildAlarmPendingIntent(context))
    }

    private fun buildAlarmPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, ClassScheduleReceiver::class.java).apply {
            action = ACTION_TICK
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getBroadcast(context, ALARM_REQ_CODE, intent, flags)
    }
}
