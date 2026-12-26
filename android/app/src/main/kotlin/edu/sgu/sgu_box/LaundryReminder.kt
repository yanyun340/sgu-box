package edu.sgu.sgu_box

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import androidx.core.app.NotificationCompat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal class LaundryReminder(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val liveChannelId = "sgu_box_laundry_live_v1"
    private val doneChannelId = "sgu_box_laundry_done_v1"

    val liveUpdateSupported: Boolean
        get() = Build.VERSION.SDK_INT >= 36

    val allowed: Boolean
        get() = manager.areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 26 ||
                manager.getNotificationChannel(liveChannelId)?.importance != NotificationManager.IMPORTANCE_NONE)

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT < 26) return
        if (manager.getNotificationChannel(liveChannelId) == null) {
            val live = NotificationChannel(
                liveChannelId,
                "洗衣实时进度",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "静默展示洗衣机/烘干机倒计时与待取衣胶囊（支持 Android 16 实时活动）"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            manager.createNotificationChannel(live)
        }
        if (manager.getNotificationChannel(doneChannelId) == null) {
            val done = NotificationChannel(
                doneChannelId,
                "洗衣完成提醒",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "洗衣或烘干倒计时结束时响铃与震动提醒及时取衣"
                enableVibration(true)
            }
            manager.createNotificationChannel(done)
        }
    }

    private fun openLaundryIntent(task: LaundryTrackedTask): PendingIntent {
        val route = if (task.machineSn > 0) {
            "/laundry?highlightSn=${task.machineSn}"
        } else {
            "/laundry"
        }
        val intent = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            putExtra(MainActivity.EXTRA_ROUTE, route)
        }
        return PendingIntent.getActivity(
            context,
            task.notificationId + 100,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun actionIntent(
        taskId: String,
        action: String,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(context, LaundryTrackerReceiver::class.java).apply {
            this.action = action
            putExtra(LaundryTrackerManager.EXTRA_TASK_ID, taskId)
        }
        return PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun accentColor(task: LaundryTrackedTask, ready: Boolean): Int {
        if (ready) return Color.parseColor("#16A34A")
        return when (task.kind) {
            "dryer" -> Color.parseColor("#D97706")
            "shoeWasher" -> Color.parseColor("#7C3AED")
            else -> Color.parseColor("#0F766E")
        }
    }

    private fun accentColorDark(task: LaundryTrackedTask, ready: Boolean): Int {
        if (ready) return Color.parseColor("#4ADE80")
        return when (task.kind) {
            "dryer" -> Color.parseColor("#FBBF24")
            "shoeWasher" -> Color.parseColor("#A78BFA")
            else -> Color.parseColor("#2DD4BF")
        }
    }

    private fun taskHeadline(task: LaundryTrackedTask): String {
        return if (task.machineSn > 0) {
            "${task.kindLabel} #${task.machineSn}"
        } else {
            task.kindLabel
        }
    }

    fun toIslandItem(
        task: LaundryTrackedTask,
        now: Long,
        multiRunning: Boolean,
        multiActive: Boolean,
    ): IslandItem {
        val ready = task.isReady(now)
        val clock = SimpleDateFormat("HH:mm", Locale.CHINA)
        val headline = taskHeadline(task)
        val locPart = task.location.ifBlank { "校园洗衣房" }
        val route = if (task.machineSn > 0) "/laundry?highlightSn=${task.machineSn}" else "/laundry"
        val chip = formatLaundryChip(task, now, multiRunning = multiRunning, multiActive = multiActive)
        val progress = if (ready) 100 else computeProgressPercent(now, task.startMs, task.endMs)
        return IslandItem(
            id = task.id,
            source = "laundry",
            chipText = chip,
            title = if (ready) "$headline 已洗好，请及时取衣" else "$headline 运行中",
            subtitle = if (ready) "$locPart · 待取衣（15 分钟后自动收起）" else "$locPart · 预计 ${clock.format(Date(task.endMs))} 完成",
            accentColorLight = accentColor(task, ready),
            accentColorDark = accentColorDark(task, ready),
            iconRes = R.drawable.ic_stat_laundry,
            progress = progress,
            priority = if (ready) 0 else 3,
            startMs = task.startMs,
            endMs = if (ready) (task.readyUntilMs.takeIf { it > 0L } ?: (now + LAUNDRY_READY_HOLD_MS)) else task.endMs,
            route = route,
            isReady = ready,
            laundryKind = task.kind,
            laundryMachineSn = task.machineSn,
            primaryActionLabel = if (ready) "已取衣" else "+5分钟",
            primaryActionType = if (ready) "laundry_stop" else "laundry_extend",
            primaryActionArg = task.id,
            secondaryActionLabel = if (ready) "+5分钟" else "停止追踪",
            secondaryActionType = if (ready) "laundry_extend" else "laundry_stop",
            secondaryActionArg = task.id,
        )
    }

    fun showTask(
        task: LaundryTrackedTask,
        now: Long,
        multiRunning: Boolean,
        multiActive: Boolean,
    ) {
        if (!allowed) return
        ensureChannels()

        val ready = task.isReady(now)
        val clock = SimpleDateFormat("HH:mm", Locale.CHINA)
        val headline = taskHeadline(task)
        val title = if (ready) "$headline 已洗好，请及时取衣" else "$headline 运行中"
        val locPart = task.location.ifBlank { "校园洗衣房" }
        val body = if (ready) {
            "$locPart · 待取衣（15 分钟后自动收起）"
        } else {
            "$locPart · 预计 ${clock.format(Date(task.endMs))} 完成"
        }
        val color = accentColor(task, ready)
        val liquidOverlayActive = LiquidIslandStore.isLiquidOverlayActive(context)

        val builder = NotificationCompat.Builder(context, liveChannelId)
            .setSmallIcon(R.drawable.ic_stat_laundry)
            .setColor(color)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(openLaundryIntent(task))

        if (ready) {
            builder
                .setWhen(task.readyUntilMs.takeIf { it > 0L } ?: (now + LAUNDRY_READY_HOLD_MS))
                .setShowWhen(true)
                .setUsesChronometer(false)
        } else {
            builder
                .setWhen(task.endMs)
                .setShowWhen(true)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
        }

        if (liveUpdateSupported && !liquidOverlayActive) {
            val progress = if (ready) 100 else computeProgressPercent(now, task.startMs, task.endMs)
            val style = NotificationCompat.ProgressStyle()
                .addProgressSegment(
                    NotificationCompat.ProgressStyle.Segment(100)
                        .setColor(color),
                )
                .setProgress(progress)
                .setStyledByProgress(true)
            val chip = formatLaundryChip(task, now, multiRunning = multiRunning, multiActive = multiActive)
            builder
                .setRequestPromotedOngoing(true)
                .setShortCriticalText(chip)
                .setStyle(style)
        } else {
            builder
                .setRequestPromotedOngoing(false)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
        }

        val extendPi = actionIntent(
            task.id,
            LaundryTrackerManager.ACTION_EXTEND,
            task.notificationId + 200,
        )
        val stopPi = actionIntent(
            task.id,
            LaundryTrackerManager.ACTION_STOP,
            task.notificationId + 300,
        )
        if (ready) {
            builder.addAction(0, "已取衣", stopPi)
            builder.addAction(0, "+5分钟", extendPi)
        } else {
            builder.addAction(0, "+5分钟", extendPi)
            builder.addAction(0, "停止追踪", stopPi)
        }

        manager.notify(task.notificationId, builder.build())
    }

    /** 到点归零时通过高优先级提醒渠道响铃/震动提示一次。 */
    fun alertDone(task: LaundryTrackedTask) {
        if (!manager.areNotificationsEnabled()) return
        ensureChannels()
        val headline = taskHeadline(task)
        val locPart = task.location.ifBlank { "校园洗衣房" }
        val stopPi = actionIntent(
            task.id,
            LaundryTrackerManager.ACTION_STOP,
            task.notificationId + 400,
        )
        val notification = NotificationCompat.Builder(context, doneChannelId)
            .setSmallIcon(R.drawable.ic_stat_laundry)
            .setContentTitle("$headline 洗好了")
            .setContentText("$locPart · 记得及时去取衣")
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(openLaundryIntent(task))
            .addAction(0, "已取衣", stopPi)
            .build()
        manager.notify(task.notificationId + 10, notification)
    }

    fun cancelDoneAlert(notificationId: Int) {
        manager.cancel(notificationId + 10)
    }

    fun cancelTask(notificationId: Int) {
        manager.cancel(notificationId)
        manager.cancel(notificationId + 10)
    }
}
