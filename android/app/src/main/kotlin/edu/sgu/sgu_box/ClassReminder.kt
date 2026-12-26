package edu.sgu.sgu_box

import android.app.AlarmManager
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

internal class ClassReminder(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val legacyChannelId = "sgu_box_next_class_v1"
    private val channelId = "sgu_box_class_live_v2"
    private val id = 4102
    private val testId = 4109

    val liveUpdateSupported: Boolean
        get() = Build.VERSION.SDK_INT >= 36

    val liveUpdateAllowed: Boolean
        get() = Build.VERSION.SDK_INT >= 36 && manager.canPostPromotedNotifications()

    val allowed: Boolean
        get() = manager.areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 26 ||
                manager.getNotificationChannel(channelId)?.importance != NotificationManager.IMPORTANCE_NONE)

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        if (manager.getNotificationChannel(legacyChannelId) != null) {
            runCatching { manager.deleteNotificationChannel(legacyChannelId) }
        }
        if (manager.getNotificationChannel(channelId) == null) {
            val channel = NotificationChannel(
                channelId,
                "课堂与下节课实况提醒",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "展示课前赶教室倒计时与上课进度（支持 Android 16 实时活动胶囊）"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun action(
        label: String,
        action: String,
        start: Long,
        requestCode: Int,
    ): NotificationCompat.Action {
        val intent = Intent(context, ClassScheduleReceiver::class.java)
            .setAction(action).putExtra("start", start)
        val pi = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Action.Builder(0, label, pi)
            .setAuthenticationRequired(true).build()
    }

    private fun openTimetableIntent(): PendingIntent {
        val open = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            putExtra(MainActivity.EXTRA_ROUTE, "/timetable")
        }
        return PendingIntent.getActivity(
            context,
            4104,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun accentColor(inClass: Boolean): Int =
        if (inClass) Color.parseColor("#0F766E") else Color.parseColor("#2563EB")

    private fun accentColorDark(inClass: Boolean): Int =
        if (inClass) Color.parseColor("#2DD4BF") else Color.parseColor("#60A5FA")

    private fun buildProgressStyle(progress: Int, inClass: Boolean): NotificationCompat.ProgressStyle {
        return NotificationCompat.ProgressStyle()
            .addProgressSegment(NotificationCompat.ProgressStyle.Segment(100).setColor(accentColor(inClass)))
            .setProgress(progress.coerceIn(0, 100))
            .setStyledByProgress(true)
    }

    fun show(
        plan: ClassroomPlan,
        canSkip: Boolean,
        now: Long = System.currentTimeMillis(),
        leadMinutes: Int = 10,
        keepLiveInClass: Boolean = true,
    ) {
        val event = plan.current ?: plan.next
        if (!plan.showReminder || event == null || !allowed) {
            manager.cancel(id)
            LiquidIslandStore.updateClassItem(context, null)
            return
        }
        ensureChannel()

        val clock = SimpleDateFormat("HH:mm", Locale.CHINA)
        val inClass = plan.current != null
        val title = (if (inClass) "上课中：" else "下节课：") + event.title
        val times = clock.format(Date(event.startMs)) + "–" + clock.format(Date(event.endMs))
        val body = listOf(event.location, event.sectionLabel, times)
            .filter { it.isNotBlank() }
            .joinToString(" · ")
        val color = accentColor(inClass)
        val windowStart = if (inClass) {
            event.startMs
        } else {
            plan.windowStartMs.takeIf { it in 1L until event.startMs }
                ?: (event.startMs - leadMinutes.coerceIn(1, 30) * MINUTE)
        }
        val windowEnd = if (inClass) event.endMs else event.startMs
        val progress = computeProgressPercent(now, windowStart, windowEnd)
        val chipText = if (inClass) {
            formatInClassChip(event.endMs - now)
        } else {
            formatPreClassChip(event.location, event.startMs - now)
        }

        // 同步到液态玻璃迷你悬浮胶囊存储
        val showOnOverlay = !inClass || keepLiveInClass
        LiquidIslandStore.updateClassItem(
            context,
            if (showOnOverlay) {
                IslandItem(
                    id = "class_${event.startMs}",
                    source = "class",
                    chipText = chipText,
                    title = title,
                    subtitle = body,
                    accentColorLight = color,
                    accentColorDark = accentColorDark(inClass),
                    iconRes = R.drawable.ic_stat_class,
                    progress = progress,
                    priority = 2,
                    startMs = windowStart,
                    endMs = windowEnd,
                    route = "/timetable",
                    inClass = inClass,
                    rawLocation = event.location,
                    primaryActionLabel = if (canSkip) {
                        if (inClass) "本节结束勿扰" else "本节不勿扰"
                    } else null,
                    primaryActionType = if (canSkip) "class_skip" else null,
                    primaryActionArg = if (canSkip) event.startMs.toString() else null,
                    secondaryActionLabel = "今日暂停",
                    secondaryActionType = "class_pause",
                    secondaryActionArg = event.startMs.toString(),
                )
            } else {
                null
            },
        )

        // 启用了液态悬浮胶囊模式时，关闭系统黑岛提升以防双岛重叠，下拉与锁屏仍保留标准通知卡片。
        val liquidOverlayActive = LiquidIslandStore.isLiquidOverlayActive(context)
        val promoteLive = liveUpdateSupported && !liquidOverlayActive && (!inClass || keepLiveInClass)

        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_stat_class)
            .setColor(color)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setWhen(windowEnd)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setContentIntent(openTimetableIntent())

        if (promoteLive) {
            builder
                .setRequestPromotedOngoing(true)
                .setStyle(buildProgressStyle(progress, inClass))
                .setShortCriticalText(chipText)
        } else {
            builder
                .setRequestPromotedOngoing(false)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
        }

        if (canSkip) {
            builder.addAction(
                action(
                    if (inClass) "本节结束勿扰" else "本节不勿扰",
                    ClassAutomationManager.SKIP,
                    event.startMs,
                    4106,
                ),
            )
        }
        builder.addAction(
            action(
                "今日暂停",
                ClassAutomationManager.PAUSE,
                event.startMs,
                4107,
            ),
        )
        manager.notify(id, builder.build())
    }

    /** 发送一条 30 秒倒计时的实况预览胶囊，供真机/模拟器立即验收（同时支持双模式）。 */
    fun showTestLiveUpdate(): Boolean {
        if (!allowed) return false
        ensureChannel()
        val now = System.currentTimeMillis()
        val endMs = now + 30_000L
        val color = accentColor(inClass = false)

        LiquidIslandStore.updateTestItem(
            context,
            IslandItem(
                id = "test_live",
                source = "test",
                chipText = "笃302·30s",
                title = "下节课：高等数学（测试预览）",
                subtitle = "笃行楼302 · 30 秒后自动收起",
                accentColorLight = color,
                accentColorDark = accentColorDark(inClass = false),
                iconRes = R.drawable.ic_stat_class,
                progress = 35,
                priority = 1,
                startMs = now,
                endMs = endMs,
                route = "/timetable",
                rawLocation = "笃行楼302",
                primaryActionLabel = "立即关闭",
                primaryActionType = "dismiss_test",
            ),
        )

        postTestNotification(endMs, now)

        val dismissIntent = Intent(context, ClassScheduleReceiver::class.java)
            .setAction(ClassAutomationManager.ACTION_DISMISS_TEST_LIVE)
        val dismissPi = PendingIntent.getBroadcast(
            context,
            4110,
            dismissIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val alarms = context.getSystemService(AlarmManager::class.java)
        runCatching {
            if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endMs, dismissPi)
            } else {
                alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endMs, dismissPi)
            }
        }.onFailure {
            runCatching { alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endMs, dismissPi) }
        }
        return true
    }

    /** 模式切换时同步重刷活跃中的 30 秒测试通知，防止系统黑岛与液态胶囊重叠。 */
    fun refreshTestLiveUpdateIfActive() {
        val now = System.currentTimeMillis()
        val activeTest = LiquidIslandStore.currentTestItem(now) ?: return
        if (!allowed) return
        ensureChannel()
        postTestNotification(activeTest.endMs, now)
    }

    private fun postTestNotification(endMs: Long, now: Long) {
        val color = accentColor(inClass = false)
        val remainMs = (endMs - now).coerceAtLeast(1_000L)
        val remainSecs = (remainMs + 999L) / 1_000L
        val dismissIntent = Intent(context, ClassScheduleReceiver::class.java)
            .setAction(ClassAutomationManager.ACTION_DISMISS_TEST_LIVE)
        val dismissPi = PendingIntent.getBroadcast(
            context,
            4110,
            dismissIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val liquidOverlayActive = LiquidIslandStore.isLiquidOverlayActive(context)
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_stat_class)
            .setColor(color)
            .setContentTitle("下节课：高等数学（测试预览）")
            .setContentText("笃行楼302 · 30 秒后自动收起")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setTimeoutAfter(remainMs + 5_000L)
            .setWhen(endMs)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setContentIntent(openTimetableIntent())
            .addAction(0, "立即关闭", dismissPi)

        if (liveUpdateSupported && !liquidOverlayActive) {
            builder
                .setRequestPromotedOngoing(true)
                .setShortCriticalText("笃302·${remainSecs}s")
                .setStyle(buildProgressStyle(35, inClass = false))
        } else {
            builder
                .setRequestPromotedOngoing(false)
                .setStyle(
                    NotificationCompat.BigTextStyle()
                        .bigText(
                            if (liquidOverlayActive) {
                                "笃行楼302 · 已切换为液态玻璃迷你悬浮胶囊（锁屏/下拉保留本通知卡片）"
                            } else {
                                "笃行楼302 · 当前系统低于 Android 16，已自动降级为常驻倒计时通知（30 秒后收起）"
                            },
                        ),
                )
        }

        manager.notify(testId, builder.build())
    }

    fun dismissTestLiveUpdate() {
        manager.cancel(testId)
        LiquidIslandStore.updateTestItem(context, null)
        val dismissIntent = Intent(context, ClassScheduleReceiver::class.java)
            .setAction(ClassAutomationManager.ACTION_DISMISS_TEST_LIVE)
        val dismissPi = PendingIntent.getBroadcast(
            context,
            4110,
            dismissIntent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        )
        if (dismissPi != null) {
            context.getSystemService(AlarmManager::class.java)?.cancel(dismissPi)
        }
    }
}
