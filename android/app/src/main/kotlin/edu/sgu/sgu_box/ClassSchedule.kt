package edu.sgu.sgu_box

internal const val MINUTE = 60_000L
private const val SHORT_BREAK = 30 * MINUTE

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
    val wakeups: List<Long>,
)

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
): ClassroomPlan {
    val active = events.filter { it.startMs >= pauseUntil && it.endMs > now - SHORT_BREAK }
    val current = active.firstOrNull { now in it.startMs until it.endMs }
    val next = active.firstOrNull { it.startMs > now }
    val wakes = sortedSetOf<Long>()
    fun wake(time: Long) {
        if (time > now) wakes.add(time)
    }

    // 只有首课或长间隔才需要课前唤醒。短课间沿用同一条通知。
    val lead = leadMinutes.coerceIn(0, 30) * MINUTE
    var previousEnd = 0L
    var showReminder = false
    if (notify) {
        for (event in active) {
            val shortGap = event.startMs - previousEnd <= SHORT_BREAK
            val showFrom = if (shortGap) previousEnd else event.startMs - lead
            if (!shortGap) wake(showFrom)
            if (now in showFrom until event.endMs) showReminder = true
            wake(event.startMs)
            wake(event.endMs)
            previousEnd = maxOf(previousEnd, event.endMs)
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
    return ClassroomPlan(current, next, showReminder, muteUntil, wakes.take(24))
}
