package edu.sgu.sgu_box

import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class LiquidIslandStoreTest {
    @Before
    fun setUp() {
        LiquidIslandStore.resetForTest()
    }

    @Test
    fun dynamicChipRecomputesForPreClassInClassLaundryAndTest() {
        val base = 1_000_000L
        val preClass = IslandItem(
            id = "c1",
            source = "class",
            chipText = "302·15m",
            title = "下节课：高数",
            subtitle = "笃行楼302",
            accentColorLight = 0,
            accentColorDark = 0,
            iconRes = 0,
            progress = 20,
            priority = 2,
            startMs = base,
            endMs = base + 15 * MINUTE,
            route = "/timetable",
            inClass = false,
            rawLocation = "笃行楼302",
        )
        assertEquals(
            "笃302·7m",
            LiquidIslandStore.computeDynamicChip(preClass, base + 8 * MINUTE, false, false),
        )

        val inClass = preClass.copy(inClass = true, endMs = base + 45 * MINUTE)
        assertEquals(
            "余25m",
            LiquidIslandStore.computeDynamicChip(inClass, base + 20 * MINUTE, false, false),
        )

        val laundry = IslandItem(
            id = "sn_400901",
            source = "laundry",
            chipText = "洗40m",
            title = "洗衣机 #400901 运行中",
            subtitle = "香樟苑",
            accentColorLight = 0,
            accentColorDark = 0,
            iconRes = 0,
            progress = 10,
            priority = 3,
            startMs = base,
            endMs = base + 40 * MINUTE,
            route = "/laundry?highlightSn=400901",
            laundryKind = "washer",
            laundryMachineSn = 400901,
        )
        assertEquals(
            "洗18m",
            LiquidIslandStore.computeDynamicChip(laundry, base + 22 * MINUTE, false, false),
        )
        assertEquals(
            "#01·18m",
            LiquidIslandStore.computeDynamicChip(laundry, base + 22 * MINUTE, true, true),
        )

        val testItem = preClass.copy(source = "test", endMs = base + 30_000L)
        assertEquals(
            "笃302·12s",
            LiquidIslandStore.computeDynamicChip(testItem, base + 18_000L, false, false),
        )
    }

    @Test
    fun styleModeParsingDefaultsToSystem() {
        assertEquals(IslandStyleMode.SYSTEM, IslandStyleMode.fromKey(null))
        assertEquals(IslandStyleMode.SYSTEM, IslandStyleMode.fromKey("unknown"))
        assertEquals(IslandStyleMode.LIQUID_OVERLAY, IslandStyleMode.fromKey("liquid_overlay"))
    }

    @Test
    fun readyLaundryItemExpiresAfterEndMsInsteadOfStickingForever() {
        val base = 10_000_000L
        val readyUntil = base + LAUNDRY_READY_HOLD_MS
        val readyLaundry = IslandItem(
            id = "washer_101",
            source = "laundry",
            chipText = "待取衣",
            title = "洗衣机 #101 已洗好，请及时取衣",
            subtitle = "香樟苑 · 待取衣",
            accentColorLight = 0,
            accentColorDark = 0,
            iconRes = 0,
            progress = 100,
            priority = 0,
            startMs = base - 40 * MINUTE,
            endMs = readyUntil,
            route = "/laundry?highlightSn=101",
            isReady = true,
            laundryKind = "washer",
            laundryMachineSn = 101,
        )
        LiquidIslandStore.setItemsForTest(laundryItems = listOf(readyLaundry))

        // 待取衣保持窗口内仍可见
        assertEquals(1, LiquidIslandStore.activeItems(readyUntil - 1_000L).size)
        // 到达并超过 readyUntilMs（endMs）后必须正常过期消失，不得因 isReady 短路永存
        assertTrue(LiquidIslandStore.activeItems(readyUntil).isEmpty())
        assertTrue(LiquidIslandStore.activeItems(readyUntil + 60_000L).isEmpty())
    }

    @Test
    fun overlayFallbackRecoveryTransitionsOnlyOnceToPreventDualIslandOverlap() {
        // 初始状态未回落，首次挂载成功不需要触发回落恢复刷新
        assertFalse(LiquidIslandStore.markOverlayMountedSuccessLocked())

        // 发生回落（false -> true），仅首次返回 true
        assertTrue(LiquidIslandStore.markOverlayFallbackLocked())
        assertFalse(LiquidIslandStore.markOverlayFallbackLocked())

        // 权限恢复重新挂载成功（true -> false），首次返回 true 触发通知重刷消除双岛重叠，后续为 false
        assertTrue(LiquidIslandStore.markOverlayMountedSuccessLocked())
        assertFalse(LiquidIslandStore.markOverlayMountedSuccessLocked())
    }
}
