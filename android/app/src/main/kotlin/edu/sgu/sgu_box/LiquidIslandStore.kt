package edu.sgu.sgu_box

import android.content.Context
import android.graphics.Color
import android.os.Build
import android.provider.Settings

internal enum class IslandStyleMode(val key: String) {
    SYSTEM("system"),
    LIQUID_OVERLAY("liquid_overlay");

    companion object {
        fun fromKey(raw: String?): IslandStyleMode =
            entries.firstOrNull { it.key == raw } ?: SYSTEM
    }
}

internal data class IslandConfig(
    val mode: IslandStyleMode = IslandStyleMode.SYSTEM,
    val offsetXdp: Int = 0,
    val offsetYdp: Int = 0,
    val scalePercent: Int = 92,
    val previewEnabled: Boolean = false,
) {
    fun toMap(overlayAllowed: Boolean): Map<String, Any> = mapOf(
        "islandMode" to mode.key,
        "islandOffsetX" to offsetXdp,
        "islandOffsetY" to offsetYdp,
        "islandScale" to scalePercent,
        "islandPreview" to previewEnabled,
        "overlayAllowed" to overlayAllowed,
    )
}

internal data class IslandItem(
    val id: String,
    val source: String, // "class" | "laundry" | "test" | "preview"
    val chipText: String,
    val title: String,
    val subtitle: String,
    val accentColorLight: Int,
    val accentColorDark: Int,
    val iconRes: Int,
    val progress: Int,
    val priority: Int, // 0=待取衣, 1=测试, 2=课表, 3=洗衣运行, 4=设置预览
    val startMs: Long,
    val endMs: Long,
    val route: String,
    val isReady: Boolean = false,
    val inClass: Boolean = false,
    val rawLocation: String = "",
    val laundryKind: String = "washer",
    val laundryMachineSn: Int = 0,
    val primaryActionLabel: String? = null,
    val primaryActionType: String? = null,
    val primaryActionArg: String? = null,
    val secondaryActionLabel: String? = null,
    val secondaryActionType: String? = null,
    val secondaryActionArg: String? = null,
)

/**
 * 统一管理双模式胶囊偏好与活跃条目（课表 + 洗衣 + 测试预览 + 设置实时预览）。
 * 使用纯进程内 WindowManager 控制器（无后台 startService 限制），
 * 且仅当悬浮窗真实挂载成功时才抑制系统实况岛，杜绝「系统岛关闭 + 悬浮窗未起」双失。
 */
internal object LiquidIslandStore {
    private const val PREFS_NAME = "sgu_box_liquid_island"
    private const val KEY_MODE = "mode"
    private const val KEY_OFFSET_X = "offset_x_dp"
    private const val KEY_OFFSET_Y = "offset_y_dp"
    private const val KEY_SCALE = "scale_percent"

    private var previewEnabled: Boolean = false
    private var classItem: IslandItem? = null
    private var laundryItems: List<IslandItem> = emptyList()
    private var testItem: IslandItem? = null
    private var dismissedSignature: String? = null
    private var lastSignature: String = ""
    private var classHydrated: Boolean = false
    private var laundryHydrated: Boolean = false
    @Volatile
    private var overlayFailedFallback: Boolean = false

    fun canDrawOverlays(context: Context): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)
    }

    @Synchronized
    fun loadConfig(context: Context): IslandConfig {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return IslandConfig(
            mode = IslandStyleMode.fromKey(prefs.getString(KEY_MODE, IslandStyleMode.SYSTEM.key)),
            offsetXdp = prefs.getInt(KEY_OFFSET_X, 0).coerceIn(-40, 60),
            offsetYdp = prefs.getInt(KEY_OFFSET_Y, 0).coerceIn(-12, 24),
            scalePercent = prefs.getInt(KEY_SCALE, 92).coerceIn(80, 120),
            previewEnabled = previewEnabled,
        )
    }

    @Synchronized
    fun isLiquidOverlayPreferred(context: Context): Boolean {
        val cfg = loadConfig(context)
        return cfg.mode == IslandStyleMode.LIQUID_OVERLAY && canDrawOverlays(context)
    }

    /** 是否应由液态悬浮胶囊接管展示（若挂载曾失败则自动回落至系统实况岛）。 */
    @Synchronized
    fun isLiquidOverlayActive(context: Context): Boolean {
        return isLiquidOverlayPreferred(context) && !overlayFailedFallback
    }

    @Synchronized
    fun currentTestItem(now: Long = System.currentTimeMillis()): IslandItem? {
        return testItem?.takeIf { now < it.endMs }
    }

    fun updateConfig(
        context: Context,
        mode: IslandStyleMode? = null,
        offsetXdp: Int? = null,
        offsetYdp: Int? = null,
        scalePercent: Int? = null,
        preview: Boolean? = null,
        notifyFlutter: Boolean = false,
    ): IslandConfig {
        val app = context.applicationContext
        val updated: IslandConfig
        val previewChangedToFalse: Boolean
        synchronized(this) {
            val prefs = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val edit = prefs.edit()
            if (mode != null) edit.putString(KEY_MODE, mode.key)
            if (offsetXdp != null) edit.putInt(KEY_OFFSET_X, offsetXdp.coerceIn(-40, 60))
            if (offsetYdp != null) edit.putInt(KEY_OFFSET_Y, offsetYdp.coerceIn(-12, 24))
            if (scalePercent != null) edit.putInt(KEY_SCALE, scalePercent.coerceIn(80, 120))
            edit.apply()

            if (mode != null) overlayFailedFallback = false
            previewChangedToFalse = preview == false && previewEnabled
            if (preview != null) {
                previewEnabled = preview
                if (preview) {
                    dismissedSignature = null
                    overlayFailedFallback = false
                }
            }
            updated = loadConfig(app)
        }
        LiquidIslandOverlayController.sync(app)
        if (notifyFlutter && previewChangedToFalse) {
            ClassAutomationManager.submit(app, "refresh")
        }
        return updated
    }

    fun updateClassItem(context: Context, item: IslandItem?) {
        val app = context.applicationContext
        val needHydrateLaundry: Boolean
        synchronized(this) {
            classItem = item
            classHydrated = true
            refreshDismissStateLocked()
            needHydrateLaundry = !laundryHydrated && isLiquidOverlayPreferred(app)
        }
        LiquidIslandOverlayController.sync(app)
        if (needHydrateLaundry) {
            LaundryTrackerManager.submit(app, "getActive")
        }
    }

    fun updateLaundryItems(context: Context, items: List<IslandItem>) {
        val app = context.applicationContext
        val needHydrateClass: Boolean
        synchronized(this) {
            laundryItems = items
            laundryHydrated = true
            refreshDismissStateLocked()
            needHydrateClass = !classHydrated && isLiquidOverlayPreferred(app)
        }
        LiquidIslandOverlayController.sync(app)
        if (needHydrateClass) {
            ClassAutomationManager.submit(app, "refresh")
        }
    }

    fun updateTestItem(context: Context, item: IslandItem?) {
        val app = context.applicationContext
        synchronized(this) {
            testItem = item
            if (item != null) {
                dismissedSignature = null
                overlayFailedFallback = false
            }
            refreshDismissStateLocked()
        }
        LiquidIslandOverlayController.sync(app)
    }

    fun dismissCurrent(context: Context) {
        val app = context.applicationContext
        val hadPreview: Boolean
        synchronized(this) {
            hadPreview = previewEnabled
            if (previewEnabled) previewEnabled = false
            dismissedSignature = currentRealSignatureLocked()
        }
        LiquidIslandOverlayController.sync(app)
        if (hadPreview) {
            ClassAutomationManager.submit(app, "refresh")
        }
    }

    @Synchronized
    internal fun markOverlayFallbackLocked(): Boolean {
        val changed = !overlayFailedFallback
        overlayFailedFallback = true
        return changed
    }

    @Synchronized
    internal fun markOverlayMountedSuccessLocked(): Boolean {
        val recovered = overlayFailedFallback
        overlayFailedFallback = false
        return recovered
    }

    /** 悬浮窗实际挂载失败或权限在后台被撤回时，立刻回落至系统原生实况岛，绝不双失。 */
    fun notifyOverlayFallback(context: Context, reason: String) {
        val app = context.applicationContext
        if (markOverlayFallbackLocked()) {
            android.util.Log.w("LiquidIsland", "悬浮胶囊不可用（$reason），已自动回落系统实况岛")
            ClassAutomationManager.submit(app, "refresh")
            LaundryTrackerManager.submit(app, "getActive")
        }
    }

    /** 悬浮窗权限恢复并重新挂载成功后，主动回刷课表与洗衣通知以消除系统实况岛与液态胶囊双岛重叠。 */
    fun notifyOverlayMountedSuccess(context: Context) {
        val app = context.applicationContext
        if (markOverlayMountedSuccessLocked()) {
            android.util.Log.i("LiquidIsland", "悬浮胶囊已恢复挂载，同步刷新通知以消除双岛重叠")
            ClassAutomationManager.submit(app, "refresh")
            LaundryTrackerManager.submit(app, "getActive")
        }
    }

    internal fun computeDynamicChip(
        item: IslandItem,
        now: Long,
        multiLaundryRunning: Boolean,
        multiLaundryActive: Boolean,
    ): String {
        return when (item.source) {
            "test" -> {
                val secs = ((item.endMs - now).coerceAtLeast(1000L) + 999L) / 1000L
                "笃302·${secs}s"
            }
            "class" -> {
                if (item.inClass) {
                    formatInClassChip(item.endMs - now)
                } else {
                    formatPreClassChip(item.rawLocation, item.endMs - now)
                }
            }
            "laundry" -> {
                val fakeTask = LaundryTrackedTask(
                    id = item.id,
                    machineSn = item.laundryMachineSn,
                    kind = item.laundryKind,
                    kindLabel = "",
                    location = "",
                    startMs = item.startMs,
                    endMs = if (item.isReady) now else item.endMs,
                    readyAlerted = item.isReady,
                    readyUntilMs = if (item.isReady) item.endMs else 0L,
                )
                formatLaundryChip(
                    fakeTask,
                    now,
                    multiRunning = multiLaundryRunning,
                    multiActive = multiLaundryActive,
                )
            }
            else -> item.chipText
        }
    }

    private fun currentRealSignatureLocked(): String {
        val parts = mutableListOf<String>()
        classItem?.let { parts.add("${it.id}:${it.endMs}:${it.isReady}") }
        for (item in laundryItems) {
            parts.add("${item.id}:${item.endMs}:${item.isReady}")
        }
        testItem?.let { parts.add("${it.id}:${it.endMs}") }
        return parts.joinToString("|")
    }

    private fun refreshDismissStateLocked() {
        val sig = currentRealSignatureLocked()
        if (sig != lastSignature) {
            lastSignature = sig
            if (sig != dismissedSignature) {
                dismissedSignature = null
            }
        }
    }

    @Synchronized
    fun activeItems(now: Long = System.currentTimeMillis()): List<IslandItem> {
        val sig = currentRealSignatureLocked()
        val realItems = mutableListOf<IslandItem>()
        if (sig.isNotEmpty() && sig != dismissedSignature) {
            classItem?.takeIf { now < it.endMs }?.let { realItems.add(it) }
            for (item in laundryItems) {
                if (now < item.endMs) realItems.add(item)
            }
            testItem?.takeIf { now < it.endMs }?.let { realItems.add(it) }
        }
        if (realItems.isNotEmpty()) {
            return realItems.sortedWith(compareBy<IslandItem> { it.priority }.thenBy { it.endMs })
        }
        if (previewEnabled) {
            return listOf(
                IslandItem(
                    id = "preview_class",
                    source = "preview",
                    chipText = "302·12m",
                    title = "下节课：高等数学（布局预览）",
                    subtitle = "笃行楼302 · 拖动下方滑块可实时微调位置与大小",
                    accentColorLight = Color.parseColor("#2563EB"),
                    accentColorDark = Color.parseColor("#60A5FA"),
                    iconRes = R.drawable.ic_stat_class,
                    progress = 42,
                    priority = 4,
                    startMs = now - 5 * MINUTE,
                    endMs = now + 12 * MINUTE,
                    route = "/timetable",
                    rawLocation = "笃行楼302",
                    primaryActionLabel = "关闭预览",
                    primaryActionType = "dismiss_preview",
                ),
            )
        }
        return emptyList()
    }

    /** 仅用于单元测试写入内存条目。 */
    @Synchronized
    internal fun setItemsForTest(
        classItem: IslandItem? = null,
        laundryItems: List<IslandItem> = emptyList(),
        testItem: IslandItem? = null,
    ) {
        this.classItem = classItem
        this.laundryItems = laundryItems
        this.testItem = testItem
        refreshDismissStateLocked()
    }

    /** 仅用于单元测试重置内存态。 */
    @Synchronized
    internal fun resetForTest() {
        previewEnabled = false
        classItem = null
        laundryItems = emptyList()
        testItem = null
        dismissedSignature = null
        lastSignature = ""
        classHydrated = false
        laundryHydrated = false
        overlayFailedFallback = false
    }
}
