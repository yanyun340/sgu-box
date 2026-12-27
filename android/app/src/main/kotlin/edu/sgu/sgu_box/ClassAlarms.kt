package edu.sgu.sgu_box

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build

internal class ClassAlarms(private val context: Context) {
    private val alarms = context.getSystemService(AlarmManager::class.java)
    val exact: Boolean
        get() = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()

    private fun intent(time: Long, backup: Boolean = false): PendingIntent {
        val intent = Intent(context, ClassScheduleReceiver::class.java).apply {
            action = ClassAutomationManager.ACTION_TICK
            data = Uri.parse("sgubox://class/$time/$backup")
        }
        return PendingIntent.getBroadcast(context, 4103, intent, PendingIntent.FLAG_IMMUTABLE)
    }

    private fun visualIntent(flags: Int = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE): PendingIntent? {
        val intent = Intent(context, ClassScheduleReceiver::class.java).apply {
            action = ClassAutomationManager.ACTION_VISUAL_TICK
        }
        return PendingIntent.getBroadcast(context, 4108, intent, flags)
    }

    private fun register(time: Long, precise: Boolean, clock: Boolean = false, backup: Boolean = false): Boolean {
        val pi = intent(time, backup)
        if (precise) {
            try {
                if (clock) {
                    val show = PendingIntent.getActivity(
                        context, 4105, Intent(context, MainActivity::class.java),
                        PendingIntent.FLAG_IMMUTABLE,
                    )
                    alarms.setAlarmClock(AlarmManager.AlarmClockInfo(time, show), pi)
                } else {
                    alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, pi)
                }
                return true
            } catch (_: SecurityException) {
                // 权限可能在检查后刚被撤回。
            }
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, pi)
        return !precise
    }

    data class Result(val times: Set<Long>, val degraded: Boolean)

    fun reconcile(prefs: SharedPreferences, plan: ClassroomPlan, force: Boolean): Result {
        val precise = exact
        val clock = prefs.getBoolean("alarmClock", false)
        val old = prefs.getStringSet("alarms", emptySet()).orEmpty().mapNotNull { it.toLongOrNull() }.toSet()
        val registered = linkedSetOf<Long>()
        val rebuild = force || prefs.getBoolean("exact", false) != precise ||
            prefs.getBoolean("degraded", false)
        var degraded = false
        for (time in plan.wakeups) {
            try {
                if ((rebuild || time !in old) && !register(time, precise, clock)) degraded = true
                registered.add(time)
            } catch (_: RuntimeException) {
                degraded = true
            }
        }
        for (time in old - registered) alarms.cancel(intent(time))
        // 撤回精确闹钟权限时系统会杀进程并删除精确闹钟。保留一个普通闹钟
        // 接续调度，正常准点执行后取消它，不额外唤醒。
        val oldBackup = prefs.getLong("backup", 0)
        val backup = if (precise && registered.isNotEmpty()) registered.first() + 2 * MINUTE else 0L
        if (oldBackup != 0L && oldBackup != backup) alarms.cancel(intent(oldBackup, true))
        if (backup != 0L && (backup != oldBackup || rebuild)) {
            try {
                register(backup, false, backup = true)
            } catch (_: RuntimeException) {
                degraded = true
            }
        }
        // 纯视觉胶囊/进度刷新走非 AllowWhileIdle 的普通 RTC 闹钟：亮屏时准时刷新，
        // 灭屏 Doze 时绝不消耗 9 分钟精确配额，不拖延上下课关键闹钟。
        val nextVisual = plan.visualWakeups.firstOrNull()
        val existingVisual = visualIntent(PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)
        if (nextVisual == null) {
            if (existingVisual != null) alarms.cancel(existingVisual)
        } else {
            val pi = visualIntent()
            if (pi != null) {
                runCatching { alarms.set(AlarmManager.RTC, nextVisual, pi) }
            }
        }

        prefs.edit().putStringSet("alarms", registered.map { it.toString() }.toSet())
            .putBoolean("exact", precise).putBoolean("degraded", degraded)
            .putLong("backup", backup).apply()
        return Result(registered, degraded)
    }
}
