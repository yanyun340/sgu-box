package edu.sgu.sgu_box

import org.junit.Assert.*
import org.junit.Test

class LaundryTrackerTest {
    private fun task(
        sn: Int = 113257,
        kind: String = "washer",
        startMin: Long = 0,
        endMin: Long = 40,
        readyAlerted: Boolean = false,
        readyUntilMin: Long = 0,
        notifId: Int = 4201,
    ) = LaundryTrackedTask(
        id = if (sn > 0) "sn_$sn" else "custom_$startMin",
        machineSn = sn,
        kind = kind,
        kindLabel = when (kind) {
            "dryer" -> "烘干机"
            "shoeWasher" -> "洗鞋机"
            else -> "洗衣机"
        },
        location = "香樟苑41栋1楼",
        startMs = startMin * MINUTE,
        endMs = endMin * MINUTE,
        readyAlerted = readyAlerted,
        readyUntilMs = readyUntilMin * MINUTE,
        notificationId = notifId,
    )

    @Test fun notificationRoutesPreserveKindAndSerialNumber() {
        for (kind in listOf("washer", "dryer", "shoeWasher")) {
            val route = task(kind = kind).notificationRoute()
            assertEquals("/laundry?highlightSn=113257&kind=$kind", route)
            assertEquals(route, sanitizeNotificationRoute(route))
        }
        assertEquals("/laundry", task(sn = 0).notificationRoute())
        assertNull(sanitizeNotificationRoute("/laundry?highlightSn=7&kind=unknown"))
        assertNull(sanitizeNotificationRoute("/laundry?highlightSn=7&kind=dryer&kind=washer"))
    }

    @Test fun singleAndMultiChipFormatting() {
        val t = task(sn = 113257, endMin = 40)
        // 单机运行返回极短 3-4 字文案，防止系统超级岛回退抓取长标题截断
        assertEquals("洗25m", formatLaundryChip(t, 15 * MINUTE, multiRunning = false, multiActive = false))

        // 1 待取衣 + 1 运行中（multiRunning=false, multiActive=true）：运行中保持紧凑 3-4 字
        assertEquals("洗4m", formatLaundryChip(t, 36 * MINUTE, multiRunning = false, multiActive = true))

        // 多机同时运行返回机号后两位+余时且 <= 7 字符
        val multiChip = formatLaundryChip(t, 15 * MINUTE, multiRunning = true, multiActive = true)
        assertEquals("#57·25m", multiChip)
        assertTrue(multiChip.length <= 7)

        // 烘干机 / 洗鞋机单机前缀
        assertEquals("烘40m", formatLaundryChip(task(kind = "dryer", endMin = 60), 20 * MINUTE, multiRunning = false))
        assertEquals("鞋18m", formatLaundryChip(task(kind = "shoeWasher", endMin = 35), 17 * MINUTE, multiRunning = false))

        // 待取衣文案
        assertEquals("待取衣", formatLaundryChip(t, 40 * MINUTE, multiRunning = false, multiActive = false))
        val multiReady = formatLaundryChip(t, 40 * MINUTE, multiRunning = false, multiActive = true)
        assertEquals("#57待取", multiReady)
        assertTrue(multiReady.length <= 7)
    }

    @Test fun reconcileLifecycleReadyAndExpire() {
        val t = task(endMin = 40)
        // 进行中：关键到点闹钟与视觉进度刷新闹钟彻底分离
        val running = reconcileLaundryTasks(listOf(t), 10 * MINUTE, liveRefresh = true)
        assertEquals(1, running.active.size)
        assertTrue(running.newlyReady.isEmpty())
        assertTrue(running.expired.isEmpty())
        assertEquals(40 * MINUTE, running.criticalWakeupMs)
        assertEquals(15 * MINUTE, running.visualWakeupMs)

        // 到点触发一次 newlyReady，并在 15 分钟后自动收起
        val atDone = reconcileLaundryTasks(listOf(t), 40 * MINUTE, liveRefresh = true)
        assertEquals(1, atDone.active.size)
        assertEquals(1, atDone.newlyReady.size)
        assertTrue(atDone.active.first().readyAlerted)
        assertEquals(55 * MINUTE, atDone.active.first().readyUntilMs)
        assertEquals(55 * MINUTE, atDone.criticalWakeupMs)
        assertNull(atDone.visualWakeupMs)

        // 待取衣期间再次协调不会重复响铃
        val holding = reconcileLaundryTasks(atDone.active, 45 * MINUTE, liveRefresh = true)
        assertEquals(1, holding.active.size)
        assertTrue(holding.newlyReady.isEmpty())

        // 超过 15 分钟后自动过期移除
        val expired = reconcileLaundryTasks(atDone.active, 55 * MINUTE, liveRefresh = true)
        assertTrue(expired.active.isEmpty())
        assertEquals(1, expired.expired.size)
        assertNull(expired.criticalWakeupMs)
        assertNull(expired.visualWakeupMs)

        // 早已过期的旧任务（例如重启后迟到 2 小时）直接过期且绝不补响铃
        val stale = reconcileLaundryTasks(listOf(t), 200 * MINUTE, liveRefresh = true)
        assertTrue(stale.active.isEmpty())
        assertTrue(stale.newlyReady.isEmpty())
        assertEquals(1, stale.expired.size)
    }

    @Test fun extendAndCalibrationBehavior() {
        val doneTask = task(endMin = 40, readyAlerted = true, readyUntilMin = 55)
        // 待取衣阶段点 +5 分钟，回到进行中并重置提醒标志
        val extended = extendLaundryTask(doneTask, 42 * MINUTE)
        assertEquals(47 * MINUTE, extended.endMs)
        assertFalse(extended.readyAlerted)
        assertEquals(0L, extended.readyUntilMs)

        // P1-2 回归：待取衣阶段收到接口延迟返回 isRunning=true, remainderMins=1 时绝不回退或二次响铃
        val noRevert = calibrateLaundryTask(
            doneTask,
            LaundryMachineSnapshot(113257, isRunning = true, isIdle = false, remainderMins = 1),
            now = 40 * MINUTE + 5_000L,
        )
        assertEquals(doneTask, noRevert)

        // P1-2 回归：设备离线（!isRunning && !isIdle）绝不误报洗好
        val running = task(endMin = 40)
        val offline = calibrateLaundryTask(
            running,
            LaundryMachineSnapshot(113257, isRunning = false, isIdle = false, remainderMins = 0),
            now = 20 * MINUTE,
        )
        assertEquals(40 * MINUTE, offline.endMs)

        // 偏差 < 2 分钟时不抖动修正
        val minorDiff = calibrateLaundryTask(
            running,
            LaundryMachineSnapshot(113257, isRunning = true, isIdle = false, remainderMins = 19),
            now = 20 * MINUTE,
        )
        assertEquals(40 * MINUTE, minorDiff.endMs)

        // 偏差 >= 2 分钟时对齐接口余时
        val majorDiff = calibrateLaundryTask(
            running,
            LaundryMachineSnapshot(113257, isRunning = true, isIdle = false, remainderMins = 25),
            now = 20 * MINUTE,
        )
        assertEquals(45 * MINUTE, majorDiff.endMs)

        // 接口明确返回空闲时提前转待取衣
        val finishedEarly = calibrateLaundryTask(
            running,
            LaundryMachineSnapshot(113257, isRunning = false, isIdle = true, remainderMins = 0),
            now = 35 * MINUTE,
        )
        assertEquals(35 * MINUTE, finishedEarly.endMs)
        assertTrue(finishedEarly.isReady(35 * MINUTE))
    }

    @Test fun notificationSlotAllocationRespectsMaxLimit() {
        val t1 = task(sn = 1, notifId = 4201)
        val t2 = task(sn = 2, notifId = 4202)
        assertEquals(4203, allocateLaundryNotificationId(listOf(t1, t2)))
        assertEquals(4202, allocateLaundryNotificationId(listOf(t1, task(sn = 3, notifId = 4203))))
    }

    @Test fun kindAwareKeysAndCalibrationPreventCrossKindCollisionAndRejectInvalidSn() {
        assertEquals("washer_101", defaultLaundryTaskId("washer", 101, 1000L))
        assertEquals("dryer_101", defaultLaundryTaskId("dryer", 101, 1000L))
        assertEquals("custom_1000", defaultLaundryTaskId("washer", 0, 1000L))

        assertTrue(isInvalidMachineStart(null, -1))
        assertTrue(isInvalidMachineStart("sn_0", 0))
        assertTrue(isInvalidMachineStart("washer_0", 0))
        assertFalse(isInvalidMachineStart(null, 0))
        assertFalse(isInvalidMachineStart("custom_999", 0))
        assertFalse(isInvalidMachineStart("washer_101", 101))

        val washer = task(sn = 101, kind = "washer", endMin = 40, notifId = 4201).copy(id = "washer_101")
        val dryer = task(sn = 101, kind = "dryer", endMin = 60, notifId = 4202).copy(id = "dryer_101")
        val manual = task(sn = 0, kind = "washer", endMin = 30, notifId = 4203).copy(id = "custom_1")

        // 同机号不同设备类型不撞键
        assertEquals(0, findExistingLaundryTaskIndex(listOf(washer, dryer), "washer_101", "washer", 101))
        assertEquals(1, findExistingLaundryTaskIndex(listOf(washer, dryer), "dryer_101", "dryer", 101))
        assertEquals(-1, findExistingLaundryTaskIndex(listOf(washer), "dryer_101", "dryer", 101))
        // 兼容旧 ID "sn_101" 在相同 kind 下平滑升级
        val legacyWasher = task(sn = 101, kind = "washer", endMin = 40, notifId = 4201)
        assertEquals(0, findExistingLaundryTaskIndex(listOf(legacyWasher), "washer_101", "washer", 101))

        // 按 (kind, machineSn) 精确校准，互不干扰，且忽略 sn <= 0
        val calibrated = calibrateLaundryTasks(
            tasks = listOf(washer, dryer, manual),
            snapshots = listOf(
                LaundryMachineSnapshot(machineSn = 0, isRunning = false, isIdle = true, remainderMins = 0, kind = "washer"),
                LaundryMachineSnapshot(machineSn = 101, isRunning = true, isIdle = false, remainderMins = 10, kind = "washer"),
                LaundryMachineSnapshot(machineSn = 101, isRunning = false, isIdle = true, remainderMins = 0, kind = "dryer"),
            ),
            now = 20 * MINUTE,
        )
        assertEquals(30 * MINUTE, calibrated[0].endMs) // washer 校准为 now + 10m
        assertEquals(20 * MINUTE, calibrated[1].endMs) // dryer 校准为已空闲
        assertEquals(30 * MINUTE, calibrated[2].endMs) // manual (sn=0) 不受 sn=0 快照误影响

        // 仅收到带 kind="dryer" 快照时绝不误校准 washer
        val isolated = calibrateLaundryTasks(
            tasks = listOf(washer),
            snapshots = listOf(
                LaundryMachineSnapshot(machineSn = 101, isRunning = false, isIdle = true, remainderMins = 0, kind = "dryer"),
            ),
            now = 20 * MINUTE,
        )
        assertEquals(40 * MINUTE, isolated.single().endMs)

        // 兼容未携带 kind 的旧版快照
        val legacyCalibrated = calibrateLaundryTasks(
            tasks = listOf(washer),
            snapshots = listOf(
                LaundryMachineSnapshot(machineSn = 101, isRunning = true, isIdle = false, remainderMins = 12, kind = null),
            ),
            now = 20 * MINUTE,
        )
        assertEquals(32 * MINUTE, legacyCalibrated.single().endMs)
    }
}
