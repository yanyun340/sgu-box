package edu.sgu.sgu_box

import kotlin.math.abs

internal const val MAX_LAUNDRY_TRACKERS = 3
internal const val LAUNDRY_READY_HOLD_MS = 15 * MINUTE
internal const val LAUNDRY_EXTEND_MS = 5 * MINUTE
private val LAUNDRY_LAST_MARKS = intArrayOf(3, 2, 1)
internal val LAUNDRY_NOTIFICATION_SLOTS = intArrayOf(4201, 4202, 4203)

internal data class LaundryTrackedTask(
    val id: String,
    val machineSn: Int,
    val kind: String,
    val kindLabel: String,
    val location: String,
    val startMs: Long,
    val endMs: Long,
    val readyAlerted: Boolean = false,
    val readyUntilMs: Long = 0L,
    val notificationId: Int = LAUNDRY_NOTIFICATION_SLOTS[0],
) {
    fun isReady(now: Long): Boolean = now >= endMs

    fun notificationRoute(): String {
        if (machineSn <= 0) return "/laundry"
        val route = "/laundry?highlightSn=$machineSn&kind=$kind"
        return sanitizeNotificationRoute(route) ?: "/laundry"
    }

    fun toMap(now: Long): Map<String, Any> = mapOf(
        "id" to id,
        "machineSn" to machineSn,
        "kind" to kind,
        "kindLabel" to kindLabel,
        "location" to location,
        "startMs" to startMs,
        "endMs" to endMs,
        "readyAlerted" to readyAlerted,
        "readyUntilMs" to readyUntilMs,
        "isReady" to isReady(now),
        "remainingMs" to (endMs - now).coerceAtLeast(0L),
        "notificationId" to notificationId,
    )
}

internal data class LaundryMachineSnapshot(
    val machineSn: Int,
    val isRunning: Boolean,
    val isIdle: Boolean,
    val remainderMins: Int,
    val kind: String? = null,
)

internal fun defaultLaundryTaskId(kind: String, machineSn: Int, now: Long): String {
    val safeKind = kind.ifBlank { "washer" }
    return if (machineSn > 0) "${safeKind}_$machineSn" else "custom_$now"
}

/** 拦截非法机号（负数，或显式按设备 ID 启动但 machineSn <= 0）；允许手动定时（无设备 ID 或 custom_ 前缀）。 */
internal fun isInvalidMachineStart(rawId: String?, machineSn: Int): Boolean {
    if (machineSn < 0) return true
    if (machineSn == 0 && !rawId.isNullOrBlank() && !rawId.startsWith("custom_")) {
        return true
    }
    return false
}

/** 按任务 ID 或 (kind, machineSn) 匹配已有追踪任务，避免不同设备类型（洗衣机/烘干机/洗鞋机）同号撞键。 */
internal fun findExistingLaundryTaskIndex(
    tasks: List<LaundryTrackedTask>,
    id: String,
    kind: String,
    machineSn: Int,
): Int {
    val normalizedKind = kind.ifBlank { "washer" }
    return tasks.indexOfFirst {
        it.id == id || (machineSn > 0 && it.machineSn == machineSn && it.kind == normalizedKind)
    }
}

/** 批量校准洗衣任务：优先按 (kind, machineSn) 精确匹配，仅对未携带 kind 的旧版快照回退按 machineSn 匹配，且严格跳过 sn <= 0。 */
internal fun calibrateLaundryTasks(
    tasks: List<LaundryTrackedTask>,
    snapshots: List<LaundryMachineSnapshot>,
    now: Long,
): List<LaundryTrackedTask> {
    val typedSnapshots = mutableMapOf<Pair<String, Int>, LaundryMachineSnapshot>()
    val legacySnapshots = mutableMapOf<Int, LaundryMachineSnapshot>()
    for (snap in snapshots) {
        if (snap.machineSn <= 0) continue
        val snapKind = snap.kind?.takeIf { it.isNotBlank() }
        if (snapKind != null) {
            typedSnapshots[snapKind to snap.machineSn] = snap
        } else {
            legacySnapshots[snap.machineSn] = snap
        }
    }
    return tasks.map { task ->
        if (task.machineSn <= 0) return@map task
        val snap = typedSnapshots[task.kind to task.machineSn]
            ?: legacySnapshots[task.machineSn]
        if (snap != null) calibrateLaundryTask(task, snap, now) else task
    }
}

internal data class LaundryReconcileResult(
    val active: List<LaundryTrackedTask>,
    val newlyReady: List<LaundryTrackedTask>,
    val expired: List<LaundryTrackedTask>,
    /** 关键状态转换闹钟（到点响铃 / 15 分钟自动收起），走精确调度。 */
    val criticalWakeupMs: Long?,
    /** 纯视觉胶囊/进度刷新点，走普通 RTC 闹钟，绝不抢占 Doze 精确配额。 */
    val visualWakeupMs: Long?,
)

internal fun allocateLaundryNotificationId(existing: List<LaundryTrackedTask>): Int {
    val used = existing.map { it.notificationId }.toSet()
    return LAUNDRY_NOTIFICATION_SLOTS.firstOrNull { it !in used } ?: LAUNDRY_NOTIFICATION_SLOTS[0]
}

/**
 * 协调洗衣追踪状态机：
 * 1. 到点但尚未超时 15 分钟的任务转入「待取衣」并放入 newlyReady（触发一次响铃提醒）；
 * 2. 超过待取衣保持窗口（15 分钟）的任务自动收起，重启后也不会对早已过期任务补响铃；
 * 3. 分离 criticalWakeupMs（到点/收起）与 visualWakeupMs（进度/胶囊刷新），避免 Doze 节流。
 */
internal fun reconcileLaundryTasks(
    tasks: List<LaundryTrackedTask>,
    now: Long,
    liveRefresh: Boolean,
): LaundryReconcileResult {
    val active = mutableListOf<LaundryTrackedTask>()
    val newlyReady = mutableListOf<LaundryTrackedTask>()
    val expired = mutableListOf<LaundryTrackedTask>()
    val criticalWakes = sortedSetOf<Long>()
    val visualWakes = sortedSetOf<Long>()

    // 统一口径：仅统计仍在运行中的任务数，避免「1 待取衣 + 1 运行中」误把运行中任务切静态胶囊。
    val runningCount = tasks.count { now < it.endMs }
    val multiRunning = runningCount > 1

    for (task in tasks) {
        val holdDeadline = if (task.readyUntilMs > 0L) {
            task.readyUntilMs
        } else {
            task.endMs + LAUNDRY_READY_HOLD_MS
        }

        if (now >= holdDeadline) {
            expired.add(task)
            continue
        }

        if (now >= task.endMs) {
            val updated = task.copy(
                readyAlerted = true,
                readyUntilMs = holdDeadline,
            )
            if (!task.readyAlerted) {
                newlyReady.add(updated)
            }
            active.add(updated)
            if (holdDeadline > now) criticalWakes.add(holdDeadline)
        } else {
            val updated = if (task.readyAlerted || task.readyUntilMs != 0L) {
                task.copy(readyAlerted = false, readyUntilMs = 0L)
            } else {
                task
            }
            active.add(updated)
            criticalWakes.add(updated.endMs)

            if (liveRefresh) {
                val remaining = updated.endMs - now
                if (remaining > 5 * MINUTE) {
                    val remMins = ((remaining + MINUTE - 1L) / MINUTE).toInt()
                    val nextMarkMins = ((remMins - 1) / 5) * 5
                    if (nextMarkMins > 0) {
                        val t = updated.endMs - nextMarkMins * MINUTE
                        if (t > now && t < updated.endMs) visualWakes.add(t)
                    }
                }
                for (mark in LAUNDRY_LAST_MARKS) {
                    val t = updated.endMs - mark * MINUTE
                    if (t > now && t < updated.endMs) {
                        visualWakes.add(t)
                        break
                    }
                }
            }
        }
    }

    val nextCritical = criticalWakes.firstOrNull()
    val nextVisual = visualWakes.firstOrNull { t ->
        nextCritical == null || t < nextCritical
    }

    return LaundryReconcileResult(
        active = active,
        newlyReady = newlyReady,
        expired = expired,
        criticalWakeupMs = nextCritical,
        visualWakeupMs = nextVisual,
    )
}

/** 延时 +5 分钟：进行中直接顺延；若已处于「待取衣」，重新恢复为进行中。 */
internal fun extendLaundryTask(
    task: LaundryTrackedTask,
    now: Long,
    addMs: Long = LAUNDRY_EXTEND_MS,
): LaundryTrackedTask {
    val newEnd = if (now >= task.endMs) now + addMs else task.endMs + addMs
    return task.copy(
        endMs = newEnd,
        readyAlerted = false,
        readyUntilMs = 0L,
    )
}

/**
 * 前台刷新洗衣页时用接口最新余时校准本地追踪任务：
 * - 已进入「待取衣」或已到点的任务不再被接口缓存延迟倒退回运行中，杜绝二次响铃；
 * - 仅当接口明确为「空闲（isIdle）」时提前转待取衣，设备离线（!isRunning && !isIdle）不误报；
 * - 偏差 ≥ 2 分钟才修正，避免接口取整抖动。
 */
internal fun calibrateLaundryTask(
    task: LaundryTrackedTask,
    snapshot: LaundryMachineSnapshot,
    now: Long,
): LaundryTrackedTask {
    if (task.readyAlerted || now >= task.endMs) return task
    if (snapshot.isIdle) {
        return task.copy(endMs = now)
    }
    if (!snapshot.isRunning || snapshot.remainderMins <= 0) {
        return task
    }
    val apiEndMs = now + snapshot.remainderMins * MINUTE
    if (abs(apiEndMs - task.endMs) < 2 * MINUTE) {
        return task
    }
    return task.copy(endMs = apiEndMs)
}

/**
 * 生成洗衣状态栏/迷你胶囊极短文本（所有状态均返回 ≤ 7 字符，杜绝系统回退抓取长标题截断）：
 * - 待取衣：单机「待取衣」，多机「#01待取」；
 * - 运行中单机：「洗25m」「烘40m」「鞋18m」（3–4 字极致紧凑）；
 * - 运行中多机：取机号后 2 位「#01·25m」（稳定 ≤ 7 字）。
 */
internal fun formatLaundryChip(
    task: LaundryTrackedTask,
    now: Long,
    multiRunning: Boolean,
    multiActive: Boolean = multiRunning,
): String {
    val kindChar = when (task.kind) {
        "dryer" -> "烘"
        "shoeWasher" -> "鞋"
        else -> "洗"
    }
    val snTag = if (task.machineSn > 0) {
        val raw = task.machineSn.toString()
        "#${if (raw.length > 2) raw.takeLast(2) else raw}"
    } else {
        kindChar
    }

    if (task.isReady(now)) {
        if (!multiActive) return "待取衣"
        return "${snTag}待取"
    }

    val mins = (((task.endMs - now).coerceAtLeast(1L) + MINUTE - 1L) / MINUTE).coerceAtLeast(1L)
    val timePart = if (mins >= 100L) "${mins / 60L}h" else "${mins}m"
    if (!multiRunning) {
        return "$kindChar$timePart"
    }
    val joined = "$snTag·$timePart"
    return if (joined.length <= 7) joined else "$kindChar$timePart"
}
