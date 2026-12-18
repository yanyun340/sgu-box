package edu.sgu.sgu_box

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal class ClassReminder(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val channelId = "sgu_box_next_class_v1"
    private val id = 4102

    val allowed: Boolean
        get() = manager.areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 26 ||
                manager.getNotificationChannel(channelId)?.importance != NotificationManager.IMPORTANCE_NONE)

    private fun action(label: String, action: String, start: Long): NotificationCompat.Action {
        val intent = Intent(context, ClassScheduleReceiver::class.java)
            .setAction(action).putExtra("start", start)
        val pi = PendingIntent.getBroadcast(
            context, id, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Action.Builder(0, label, pi)
            .setAuthenticationRequired(true).build()
    }

    fun show(plan: ClassroomPlan, canSkip: Boolean) {
        val event = plan.current ?: plan.next
        if (!plan.showReminder || event == null || !allowed) {
            manager.cancel(id)
            return
        }
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(channelId) == null) {
            val channel = NotificationChannel(channelId, "课堂与下节课提醒", NotificationManager.IMPORTANCE_LOW)
            channel.setShowBadge(false)
            channel.enableVibration(false)
            channel.setSound(null, null)
            manager.createNotificationChannel(channel)
        }

        val clock = SimpleDateFormat("HH:mm", Locale.CHINA)
        val inClass = plan.current != null
        val title = (if (inClass) "上课中：" else "下节课：") + event.title
        val times = clock.format(Date(event.startMs)) + "–" + clock.format(Date(event.endMs))
        val body = listOf(event.location, event.sectionLabel, times).filter { it.isNotBlank() }
            .joinToString(" · ")
        val open = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pi = PendingIntent.getActivity(context, 4104, open, PendingIntent.FLAG_IMMUTABLE)
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setWhen(if (inClass) event.endMs else event.startMs)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setContentIntent(pi)
        if (canSkip) {
            builder.addAction(action(
                if (inClass) "本节结束勿扰" else "本节不勿扰",
                ClassAutomationManager.SKIP, event.startMs,
            ))
        }
        builder.addAction(action("今日暂停", ClassAutomationManager.PAUSE, event.startMs))
        manager.notify(id, builder.build())
    }
}
