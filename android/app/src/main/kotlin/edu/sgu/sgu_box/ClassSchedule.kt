package edu.sgu.sgu_box

internal const val MINUTE = 60_000L
private const val SHORT_BREAK = 30 * MINUTE
private val PRE_CLASS_REFRESH_MARKS = intArrayOf(25, 20, 15, 10, 5, 3, 2, 1)
private val CAMPUS_PREFIX_REGEX = Regex("^(本校区|黄田坝|南区|北区|东区|西区)")
private val ROOM_CODE_REGEX = Regex("([A-Za-z]?\\d{2,4}[A-Za-z]?)$")
private val PAREN_NOTE_REGEX = Regex("[（(][^）)]*[）)]")
private val BUILDING_SUFFIX_REGEX = Regex("(教学楼|实验楼|综合楼|实训楼|体育馆|大楼|楼)$")

internal data class ClassEvent(
    val title: String,
    val location: String,
    val sectionLabel: String,
    val startMs: Long,
    val endMs: Long,
)

internal data class ClassroomPlan(
    val current: ClassEvent?,
    val next: ClassEvent?,
    val showReminder: Boolean,
    val muteUntil: Long?,
    /** 关键状态转换闹钟（课前展示起点、上下课与勿扰切换），走精确调度并参与延迟监控。 */
    val wakeups: List<Long>,
    val windowStartMs: Long = 0L,
    /** 纯视觉胶囊/进度刷新点，走非 Doze-AllowWhileIdle 轻量刷新，不抢占关键闹钟配额。 */
    val visualWakeups: List<Long> = emptyList(),
)

/**
 * 将教室全名压缩为适配 Android 16 状态栏胶囊（≤ 4 字）的短码，
 * 例如「笃行楼302」→「笃302」、「南区实验楼B301」→「B301」、「田家炳体育馆」→「田家炳」。
 */
internal fun compactClassroomLabel(location: String): String {
    val cleaned = location.replace(PAREN_NOTE_REGEX, "")
        .replace(Regex("\\s+"), "")
        .trim()
    if (cleaned.isEmpty()) return ""

    val withoutCampus = cleaned.replace(CAMPUS_PREFIX_REGEX, "").ifEmpty { cleaned }
    val roomMatch = ROOM_CODE_REGEX.find(withoutCampus)
    if (roomMatch != null) {
        val code = roomMatch.groupValues[1]
        val prefix = withoutCampus.substring(0, roomMatch.range.first)
            .replace(BUILDING_SUFFIX_REGEX, "")
            .trim('-', '_', '·')
        if (code.length >= 4 || prefix.isEmpty()) {
            return if (code.length > 4) code.takeLast(4) else code
        }
        return "${prefix.first()}$code"
    }

    val stripped = withoutCampus.replace(BUILDING_SUFFIX_REGEX, "").ifEmpty { withoutCampus }
    return stripped.take(3)
}

/**
 * 生成课前状态栏胶囊极短文本（严格控制在 ≤ 7 字符，避开 Android 16 96dp 截断隐藏阈值）。
 * 当「楼首字+房号·两位数分钟」超 7 字时优先保留完整房号（如 302·15m），绝不截断房间号末尾数字。
 */
internal fun formatPreClassChip(location: String, remainingMs: Long): String {
    val mins = ((remainingMs.coerceAtLeast(1L) + MINUTE - 1L) / MINUTE).coerceAtLeast(1L)
    val timePart = if (mins >= 60L) "${mins / 60L}h" else "${mins}m"
    val shortLoc = compactClassroomLabel(location)
    if (shortLoc.isEmpty()) return "课前$timePart"

    val joined = "$shortLoc·$timePart"
    if (joined.length <= 7) return joined

    val roomCode = ROOM_CODE_REGEX.find(shortLoc)?.groupValues?.get(1)
    if (roomCode != null) {
        val roomJoined = "$roomCode·$timePart"
        if (roomJoined.length <= 7) return roomJoined
        val digitsOnly = roomCode.filter { it.isDigit() }
        if (digitsOnly.isNotEmpty() && "$digitsOnly·$timePart".length <= 7) {
            return "$digitsOnly·$timePart"
        }
    }

    val maxLocLen = (7 - 1 - timePart.length).coerceAtLeast(1)
    return "${shortLoc.take(maxLocLen)}·$timePart"
}

/** 生成上课中状态栏/迷你胶囊极短文本（如「余25m」），防止系统回退抓取长标题导致截断。 */
internal fun formatInClassChip(remainingMs: Long): String {
    val mins = ((remainingMs.coerceAtLeast(1L) + MINUTE - 1L) / MINUTE).coerceAtLeast(1L)
    return if (mins >= 100L) "余${mins / 60L}h" else "余${mins}m"
}

/** 计算当前进度百分比（0..100），用于 NotificationCompat.ProgressStyle。 */
internal fun computeProgressPercent(now: Long, startMs: Long, endMs: Long): Int {
    if (endMs <= startMs) return 100
    if (now <= startMs) return 0
    if (now >= endMs) return 100
    return (((now - startMs) * 100L) / (endMs - startMs)).toInt().coerceIn(0, 100)
}

/** 校验通知深链路由白名单（拒绝非 ASCII 数字、超长机号及未知路径）。 */
internal fun sanitizeNotificationRoute(raw: String?): String? {
    val trimmed = raw?.trim().orEmpty()
    if (trimmed == "/timetable" || trimmed == "/laundry") return trimmed
    if (trimmed.startsWith("/laundry?highlightSn=")) {
        val snPart = trimmed.removePrefix("/laundry?highlightSn=")
        if (snPart.length in 1..12 && snPart.all { it in '0'..'9' }) {
            return trimmed
        }
    }
    return null
}

/** 输入按开始时间排序。每次按真实时间计算，迟到的广播不会补做已经过期的动作。 */
internal fun classroomPlan(
    events: List<ClassEvent>,
    now: Long,
    mute: Boolean,
    notify: Boolean,
    leadMinutes: Int,
    keepBreak: Boolean,
    pauseUntil: Long = 0,
    skipStart: Long = 0,
    liveRefresh: Boolean = false,
    keepLiveInClass: Boolean = true,
): ClassroomPlan {
    val active = events.filter { it.startMs >= pauseUntil && it.endMs > now - SHORT_BREAK }
    val current = active.firstOrNull { now in it.startMs until it.endMs }
    val next = active.firstOrNull { it.startMs > now }
    val wakes = sortedSetOf<Long>()
    val visualWakes = sortedSetOf<Long>()
    fun wake(time: Long) {
        if (time > now) wakes.add(time)
    }

    // 只有首课或长间隔才需要课前唤醒。短课间沿用同一条通知。
    val lead = leadMinutes.coerceIn(0, 30) * MINUTE
    var previousEnd = 0L
    var showReminder = false
    var windowStartMs = 0L
    if (notify) {
        for (event in active) {
            val shortGap = event.startMs - previousEnd <= SHORT_BREAK
            val showFrom = if (shortGap) previousEnd else event.startMs - lead
            if (!shortGap) wake(showFrom)
            if (now in showFrom until event.endMs) {
                showReminder = true
                if (windowStartMs == 0L) windowStartMs = showFrom
            }
            wake(event.startMs)
            wake(event.endMs)
            previousEnd = maxOf(previousEnd, event.endMs)
        }
    }

    // Android 16 Live Updates / 液态胶囊：视觉刷新点与关键闹钟彻底分离，避免 Doze 节流。
    if (liveRefresh && showReminder) {
        if (current != null && keepLiveInClass) {
            val remaining = current.endMs - now
            if (remaining > 5 * MINUTE) {
                val remMins = ((remaining + MINUTE - 1L) / MINUTE).toInt()
                val nextMarkMins = ((remMins - 1) / 5) * 5
                if (nextMarkMins > 0) {
                    val t = current.endMs - nextMarkMins * MINUTE
                    if (t > now && t < current.endMs && t !in wakes) visualWakes.add(t)
                }
            }
            for (mark in intArrayOf(3, 2, 1)) {
                val t = current.endMs - mark * MINUTE
                if (t > now && t < current.endMs && t !in wakes) {
                    visualWakes.add(t)
                    break
                }
            }
        } else if (current == null && next != null) {
            for (mark in PRE_CLASS_REFRESH_MARKS) {
                val t = next.startMs - mark * MINUTE
                if (t > now && t >= windowStartMs && t < next.startMs && t !in wakes) {
                    visualWakes.add(t)
                }
            }
        }
    }

    // 勿扰与通知独立。重叠、首尾相接的课程不能在中间恢复铃声。
    var muteUntil: Long? = null
    if (mute) {
        var start = 0L
        var end = 0L
        fun finishWindow() {
            if (end == 0L) return
            wake(start)
            wake(end)
            if (now in start until end) muteUntil = end
        }
        for (event in active) {
            if (event.startMs == skipStart) continue
            if (end == 0L || event.startMs - end > (if (keepBreak) SHORT_BREAK else 0L)) {
                finishWindow()
                start = event.startMs
            }
            end = maxOf(end, event.endMs)
        }
        finishWindow()
    }
    // 预排多个独立闹钟，保留空间给用户的其他应用和系统闹钟。
    return ClassroomPlan(
        current = current,
        next = next,
        showReminder = showReminder,
        muteUntil = muteUntil,
        wakeups = wakes.take(24),
        windowStartMs = windowStartMs,
        visualWakeups = visualWakes.take(1),
    )
}
