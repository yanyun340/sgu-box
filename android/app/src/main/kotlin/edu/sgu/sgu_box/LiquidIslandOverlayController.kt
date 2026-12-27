package edu.sgu.sgu_box

import android.annotation.SuppressLint
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.GestureDetector
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 进程内主线程原生液态玻璃迷你悬浮胶囊控制器：
 * - 直接使用 Application Context + WindowManager 挂载 TYPE_APPLICATION_OVERLAY，
 *   彻底规避 Android 8–17 后台 startService 限制（无 BackgroundServiceStartNotAllowedException）；
 * - 复用胶囊视图与手势识别器、展开浮卡原地刷新不闪烁、支持返回键与上滑关闭；
 * - 浅/深色自适应高对比度磨砂质感（不启用胶囊级 FLAG_BLUR_BEHIND，彻底消除直角灰框残影）；
 * - 权限撤销或挂载异常自动触发 LiquidIslandStore.notifyOverlayFallback 回落系统实况岛。
 */
internal object LiquidIslandOverlayController {
    private val mainHandler = Handler(Looper.getMainLooper())

    private var appContext: Context? = null
    private var wm: WindowManager? = null
    private var keyguard: KeyguardManager? = null

    // 胶囊复用视图与子控件引用（避免每次刷新重绑 GestureDetector）
    private var pillContainer: LinearLayout? = null
    private var pillIcon: ImageView? = null
    private var pillLabel: TextView? = null
    private var pillBadge: TextView? = null
    private var pillParams: WindowManager.LayoutParams? = null

    // 展开浮卡复用视图与行引用（支持原地更新倒计时与进度，不每秒拆建闪烁）
    private var expandedBackdrop: FrameLayout? = null
    private var expandedCard: SwipeDismissCardLayout? = null
    private var expandedItemIds: List<String> = emptyList()
    private val expandedRowHolders = mutableMapOf<String, ExpandedRowHolder>()

    private var items: List<IslandItem> = emptyList()
    private var selectedIndex: Int = 0
    private var isScreenLocked: Boolean = false
    private var isLandscape: Boolean = false
    private var listenersRegistered: Boolean = false

    private data class ExpandedRowHolder(
        val chipText: TextView,
        val progressBar: ProgressBar,
    )

    private val refreshTicker = object : Runnable {
        override fun run() {
            val ctx = appContext ?: return
            syncOnMain(ctx)
        }
    }

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val ctx = appContext ?: return
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    isScreenLocked = true
                    collapseExpanded()
                    updateVisibility()
                }
                Intent.ACTION_USER_PRESENT, Intent.ACTION_SCREEN_ON -> {
                    isScreenLocked = keyguard?.isKeyguardLocked == true
                    syncOnMain(ctx)
                }
            }
        }
    }

    private val configCallbacks = object : ComponentCallbacks {
        override fun onConfigurationChanged(newConfig: Configuration) {
            val ctx = appContext ?: return
            isLandscape = newConfig.orientation == Configuration.ORIENTATION_LANDSCAPE
            if (isLandscape) collapseExpanded()
            // 浅/深色切换时强制重绘展开浮卡颜色
            if (expandedBackdrop != null) {
                expandedItemIds = emptyList()
            }
            syncOnMain(ctx)
        }

        @Deprecated("Deprecated in Java")
        override fun onLowMemory() {}
    }

    fun sync(context: Context) {
        val app = context.applicationContext
        if (Looper.myLooper() == Looper.getMainLooper()) {
            syncOnMain(app)
        } else {
            mainHandler.post { syncOnMain(app) }
        }
    }

    private fun ensureInitialized(app: Context) {
        if (appContext == null) {
            appContext = app
            wm = app.getSystemService(WindowManager::class.java)
            keyguard = app.getSystemService(KeyguardManager::class.java)
        }
        if (!listenersRegistered) {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            runCatching {
                if (Build.VERSION.SDK_INT >= 33) {
                    app.registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
                } else {
                    @Suppress("DEPRECATION")
                    app.registerReceiver(screenReceiver, filter)
                }
            }
            runCatching { app.registerComponentCallbacks(configCallbacks) }
            listenersRegistered = true
        }
    }

    private fun teardownAll(app: Context) {
        mainHandler.removeCallbacks(refreshTicker)
        collapseExpanded()
        removePill()
        if (listenersRegistered) {
            runCatching { app.unregisterReceiver(screenReceiver) }
            runCatching { app.unregisterComponentCallbacks(configCallbacks) }
            listenersRegistered = false
        }
    }

    private fun syncOnMain(app: Context) {
        mainHandler.removeCallbacks(refreshTicker)
        val cfg = LiquidIslandStore.loadConfig(app)
        val canDraw = LiquidIslandStore.canDrawOverlays(app)
        if (cfg.mode != IslandStyleMode.LIQUID_OVERLAY) {
            teardownAll(app)
            return
        }
        if (!canDraw) {
            teardownAll(app)
            LiquidIslandStore.notifyOverlayFallback(app, "overlay_permission_revoked")
            return
        }

        val now = System.currentTimeMillis()
        items = LiquidIslandStore.activeItems(now)
        if (items.isEmpty()) {
            teardownAll(app)
            return
        }

        ensureInitialized(app)
        if (selectedIndex >= items.size) selectedIndex = 0
        isScreenLocked = keyguard?.isKeyguardLocked == true
        isLandscape = app.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

        val ok = renderPill(app, now, cfg)
        if (!ok) {
            teardownAll(app)
            LiquidIslandStore.notifyOverlayFallback(app, "window_add_failed")
            return
        }
        LiquidIslandStore.notifyOverlayMountedSuccess(app)

        if (expandedBackdrop != null) {
            updateOrRenderExpandedCard(app, now)
        }
        updateVisibility()

        if (!isScreenLocked && !isLandscape) {
            val interval = if (items.any { it.source == "test" }) 1_000L else 30_000L
            mainHandler.postDelayed(refreshTicker, interval)
        }
    }

    private fun dp(app: Context, value: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, app.resources.displayMetrics)
            .roundToInt()

    private fun isDarkMode(app: Context): Boolean =
        (app.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES

    private fun accentFor(item: IslandItem, dark: Boolean): Int =
        if (dark) item.accentColorDark else item.accentColorLight

    private fun overlayWindowType(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

    private fun laundryConcurrency(now: Long): Pair<Boolean, Boolean> {
        val laundry = items.filter { it.source == "laundry" }
        val multiActive = laundry.size > 1
        val multiRunning = laundry.count { !it.isReady && now < it.endMs } > 1
        return multiRunning to multiActive
    }

    private fun dynamicChip(item: IslandItem, now: Long): String {
        val (multiRunning, multiActive) = laundryConcurrency(now)
        return LiquidIslandStore.computeDynamicChip(item, now, multiRunning, multiActive)
    }

    private fun updateVisibility() {
        val visible = !isScreenLocked && !isLandscape && items.isNotEmpty()
        pillContainer?.visibility = if (visible) View.VISIBLE else View.GONE
        if (!visible) collapseExpanded()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun renderPill(app: Context, now: Long, cfg: IslandConfig): Boolean {
        val windowManager = wm ?: return false
        val scale = cfg.scalePercent / 100f
        val dark = isDarkMode(app)
        val active = items[selectedIndex]
        val accent = accentFor(active, dark)

        val pillHeightPx = dp(app, 23f * scale).coerceAtLeast(dp(app, 18f))
        val hPad = dp(app, 7f * scale)
        val iconSize = dp(app, 13f * scale)
        val cornerRadius = pillHeightPx / 2f

        val isNewView = pillContainer == null
        val container = pillContainer ?: LinearLayout(app).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            elevation = dp(app, 3f).toFloat()
            attachPillGestures(app, this)
        }

        val iconView = pillIcon ?: ImageView(app).also {
            pillIcon = it
            container.addView(it)
        }
        val labelView = pillLabel ?: TextView(app).also {
            it.isSingleLine = true
            it.ellipsize = TextUtils.TruncateAt.END
            it.typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            it.fontFeatureSettings = "tnum"
            pillLabel = it
            container.addView(it)
        }
        val badgeView = pillBadge ?: TextView(app).also {
            it.typeface = Typeface.DEFAULT_BOLD
            pillBadge = it
            container.addView(it)
        }

        container.setPadding(hPad, 0, hPad, 0)
        // 液态磨砂质感底色 + 高光玻璃描边（不使用窗口级 FLAG_BLUR_BEHIND，彻底避免直角灰框残影）
        container.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            this.cornerRadius = cornerRadius
            setColor(if (dark) Color.parseColor("#E01E293B") else Color.parseColor("#EBFFFFFF"))
            setStroke(
                dp(app, 0.9f).coerceAtLeast(1),
                if (dark) Color.parseColor("#59FFFFFF") else Color.parseColor("#D9CBD5E1"),
            )
        }

        iconView.setImageResource(active.iconRes)
        iconView.setColorFilter(accent)
        iconView.layoutParams = LinearLayout.LayoutParams(iconSize, iconSize).apply {
            marginEnd = dp(app, 4f * scale)
        }

        labelView.text = dynamicChip(active, now)
        labelView.setTextSize(TypedValue.COMPLEX_UNIT_SP, (11f * scale).coerceIn(9.5f, 13.5f))
        labelView.setTextColor(if (dark) Color.parseColor("#F8FAFC") else Color.parseColor("#0F172A"))
        labelView.maxWidth = dp(app, 86f * scale)

        if (items.size > 1) {
            badgeView.visibility = View.VISIBLE
            badgeView.text = "·${items.size}"
            badgeView.setTextSize(TypedValue.COMPLEX_UNIT_SP, (9.5f * scale).coerceIn(8.5f, 11.5f))
            badgeView.setTextColor(accent)
            badgeView.setPadding(dp(app, 2.5f * scale), 0, 0, 0)
        } else {
            badgeView.visibility = View.GONE
        }

        val (posX, posY) = computePillPosition(app, pillHeightPx, cfg)
        val params = pillParams ?: WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            pillHeightPx,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            if (Build.VERSION.SDK_INT >= 30) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            } else if (Build.VERSION.SDK_INT >= 28) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }

        params.height = pillHeightPx
        params.x = posX
        params.y = posY

        return if (isNewView) {
            pillContainer = container
            pillParams = params
            runCatching { windowManager.addView(container, params) }
                .onFailure {
                    pillContainer = null
                    pillIcon = null
                    pillLabel = null
                    pillBadge = null
                    pillParams = null
                }
                .isSuccess
        } else {
            runCatching { windowManager.updateViewLayout(container, params) }.isSuccess
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun attachPillGestures(app: Context, view: View) {
        val detector = GestureDetector(
            app,
            object : GestureDetector.SimpleOnGestureListener() {
                override fun onDown(e: MotionEvent): Boolean = true

                override fun onSingleTapUp(e: MotionEvent): Boolean {
                    if (expandedBackdrop == null) {
                        expandedItemIds = emptyList()
                        updateOrRenderExpandedCard(app, System.currentTimeMillis())
                    } else {
                        collapseExpanded()
                    }
                    return true
                }

                override fun onFling(
                    e1: MotionEvent?,
                    e2: MotionEvent,
                    velocityX: Float,
                    velocityY: Float,
                ): Boolean {
                    if (e1 == null) return false
                    val dx = e2.rawX - e1.rawX
                    val dy = e2.rawY - e1.rawY
                    if (abs(dx) > abs(dy) && abs(dx) > dp(app, 22f)) {
                        if (items.size > 1) {
                            // 多任务时左右轻滑专用于切换任务，避免误隐藏全部提醒
                            selectedIndex = if (dx > 0) {
                                (selectedIndex + 1) % items.size
                            } else {
                                (selectedIndex - 1 + items.size) % items.size
                            }
                            renderPill(app, System.currentTimeMillis(), LiquidIslandStore.loadConfig(app))
                            return true
                        } else if (dx > dp(app, 36f)) {
                            LiquidIslandStore.dismissCurrent(app)
                            return true
                        }
                    } else if (dy < -dp(app, 20f)) {
                        // 上滑胶囊快速临时隐藏
                        LiquidIslandStore.dismissCurrent(app)
                        return true
                    }
                    return false
                }
            },
        )
        view.setOnTouchListener { _, event -> detector.onTouchEvent(event) }
    }

    private fun computePillPosition(app: Context, pillHeightPx: Int, cfg: IslandConfig): Pair<Int, Int> {
        val windowManager = wm
        val dm = app.resources.displayMetrics
        var screenW = dm.widthPixels
        var statusBarH = dp(app, 32f)
        var cutoutRect: Rect? = null

        if (Build.VERSION.SDK_INT >= 30 && windowManager != null) {
            val metrics = windowManager.maximumWindowMetrics
            screenW = metrics.bounds.width()
            val insets = metrics.windowInsets
            val barInsets = insets.getInsetsIgnoringVisibility(WindowInsets.Type.statusBars())
            if (barInsets.top > 0) statusBarH = barInsets.top
            val cutout = insets.displayCutout
            if (cutout != null) {
                cutoutRect = cutout.boundingRectTop.takeIf { !it.isEmpty }
                    ?: cutout.boundingRects.firstOrNull { !it.isEmpty && it.top <= statusBarH }
            }
        } else {
            val resId = app.resources.getIdentifier("status_bar_height", "dimen", "android")
            if (resId > 0) statusBarH = app.resources.getDimensionPixelSize(resId)
        }

        val (baseX, baseY) = if (cutoutRect != null && abs(cutoutRect.centerX() - screenW / 2) < screenW / 4) {
            val x = cutoutRect.right + dp(app, 6f)
            val y = cutoutRect.top + ((cutoutRect.height() - pillHeightPx) / 2)
            x to y
        } else if (cutoutRect != null && cutoutRect.left < screenW / 3) {
            val x = cutoutRect.right + dp(app, 8f)
            val y = cutoutRect.top + ((cutoutRect.height() - pillHeightPx) / 2)
            x to y
        } else {
            val x = (screenW * 0.56f).roundToInt()
            val y = ((statusBarH - pillHeightPx) / 2).coerceAtLeast(dp(app, 4f))
            x to y
        }

        val finalX = (baseX + dp(app, cfg.offsetXdp.toFloat()))
            .coerceIn(dp(app, 6f), (screenW - dp(app, 68f)).coerceAtLeast(dp(app, 6f)))
        val finalY = (baseY + dp(app, cfg.offsetYdp.toFloat()))
            .coerceIn(dp(app, 2f), dp(app, 64f))
        return finalX to finalY
    }

    private fun updateOrRenderExpandedCard(app: Context, now: Long) {
        if (items.isEmpty()) {
            collapseExpanded()
            return
        }
        val currentIds = items.map { "${it.id}:${it.isReady}:${it.primaryActionLabel}" }
        // 条目结构未变时仅原地刷新文案和进度条，不拆建窗口、绝不闪烁或打断按钮点击
        if (expandedBackdrop != null && currentIds == expandedItemIds) {
            for (item in items) {
                val holder = expandedRowHolders[item.id] ?: continue
                holder.chipText.text = dynamicChip(item, now)
                holder.progressBar.progress =
                    if (item.isReady) 100 else computeProgressPercent(now, item.startMs, item.endMs)
            }
            return
        }

        collapseExpanded()
        val windowManager = wm ?: return
        val dark = isDarkMode(app)
        val dm = app.resources.displayMetrics
        val cardWidth = minOf(dm.widthPixels - dp(app, 24f), dp(app, 356f))

        val backdrop = object : FrameLayout(app) {
            private var hadWindowFocus = false

            override fun dispatchKeyEvent(event: KeyEvent): Boolean {
                if (event.keyCode == KeyEvent.KEYCODE_BACK && event.action == KeyEvent.ACTION_UP) {
                    collapseExpanded()
                    return true
                }
                return super.dispatchKeyEvent(event)
            }

            override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
                super.onWindowFocusChanged(hasWindowFocus)
                if (hasWindowFocus) {
                    hadWindowFocus = true
                } else if (hadWindowFocus) {
                    // 来电、下拉通知栏、按 Home 或切换后台导致浮卡失焦时自动收起，避免遮罩滞留全屏
                    mainHandler.post {
                        if (expandedBackdrop === this) collapseExpanded()
                    }
                }
            }

            override fun onTouchEvent(event: MotionEvent): Boolean {
                if (event.actionMasked == MotionEvent.ACTION_OUTSIDE) {
                    collapseExpanded()
                    return true
                }
                return super.onTouchEvent(event)
            }
        }.apply {
            setBackgroundColor(Color.parseColor("#33000000"))
            isFocusableInTouchMode = true
            setOnClickListener { collapseExpanded() }
        }

        val card = SwipeDismissCardLayout(app, dp(app, 26f)) { collapseExpanded() }.apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(app, 14f), dp(app, 12f), dp(app, 14f), dp(app, 12f))
            elevation = dp(app, 10f).toFloat()
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(app, 20f).toFloat()
                setColor(if (dark) Color.parseColor("#F01E293B") else Color.parseColor("#F5FFFFFF"))
                setStroke(
                    dp(app, 1f),
                    if (dark) Color.parseColor("#4DFFFFFF") else Color.parseColor("#CBD5E1"),
                )
            }
            isClickable = true
        }

        expandedRowHolders.clear()
        for ((index, item) in items.withIndex()) {
            if (index > 0) {
                val divider = View(app).apply {
                    setBackgroundColor(
                        if (dark) Color.parseColor("#26FFFFFF") else Color.parseColor("#1F0F172A"),
                    )
                    layoutParams = LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        dp(app, 0.8f).coerceAtLeast(1),
                    ).apply {
                        topMargin = dp(app, 10f)
                        bottomMargin = dp(app, 10f)
                    }
                }
                card.addView(divider)
            }
            card.addView(buildExpandedItemRow(app, item, now, dark))
        }

        backdrop.addView(
            card,
            FrameLayout.LayoutParams(cardWidth, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                topMargin = dp(app, 46f)
            },
        )

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
            PixelFormat.TRANSLUCENT,
        ).apply {
            if (Build.VERSION.SDK_INT >= 30) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            } else if (Build.VERSION.SDK_INT >= 28) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }

        expandedBackdrop = backdrop
        expandedCard = card
        expandedItemIds = currentIds
        runCatching {
            windowManager.addView(backdrop, params)
            backdrop.requestFocus()
        }.onFailure {
            expandedBackdrop = null
            expandedCard = null
            expandedItemIds = emptyList()
            expandedRowHolders.clear()
        }
    }

    private fun buildExpandedItemRow(app: Context, item: IslandItem, now: Long, dark: Boolean): View {
        val accent = accentFor(item, dark)
        val row = LinearLayout(app).apply {
            orientation = LinearLayout.VERTICAL
        }

        val header = LinearLayout(app).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setOnClickListener {
                collapseExpanded()
                openRoute(app, item.route)
            }
        }

        val iconBox = FrameLayout(app).apply {
            val size = dp(app, 30f)
            layoutParams = LinearLayout.LayoutParams(size, size).apply {
                marginEnd = dp(app, 10f)
            }
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor((accent and 0x00FFFFFF) or 0x26000000)
            }
            addView(
                ImageView(app).apply {
                    setImageResource(item.iconRes)
                    setColorFilter(accent)
                    val inner = dp(app, 16f)
                    layoutParams = FrameLayout.LayoutParams(inner, inner, Gravity.CENTER)
                },
            )
        }
        header.addView(iconBox)

        val textCol = LinearLayout(app).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        textCol.addView(
            TextView(app).apply {
                text = item.title
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                typeface = Typeface.DEFAULT_BOLD
                setTextColor(if (dark) Color.parseColor("#F8FAFC") else Color.parseColor("#0F172A"))
                isSingleLine = true
                ellipsize = TextUtils.TruncateAt.END
            },
        )
        textCol.addView(
            TextView(app).apply {
                text = item.subtitle
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setTextColor(if (dark) Color.parseColor("#CBD5E1") else Color.parseColor("#475569"))
                isSingleLine = true
                ellipsize = TextUtils.TruncateAt.END
            },
        )
        header.addView(textCol)

        val chipView = TextView(app).apply {
            text = dynamicChip(item, now)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(accent)
            setPadding(dp(app, 8f), 0, 0, 0)
            fontFeatureSettings = "tnum"
        }
        header.addView(chipView)
        row.addView(header)

        val progress = if (item.isReady) 100 else computeProgressPercent(now, item.startMs, item.endMs)
        val bar = ProgressBar(app, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            this.progress = progress
            progressTintList = ColorStateList.valueOf(accent)
            progressBackgroundTintList = ColorStateList.valueOf(
                if (dark) Color.parseColor("#33FFFFFF") else Color.parseColor("#1F0F172A"),
            )
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(app, 4f),
            ).apply {
                topMargin = dp(app, 8f)
            }
        }
        row.addView(bar)
        expandedRowHolders[item.id] = ExpandedRowHolder(chipView, bar)

        val actions = LinearLayout(app).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(app, 8f)
            }
        }

        fun addChipButton(label: String, highlighted: Boolean, onClick: () -> Unit) {
            val btn = TextView(app).apply {
                text = label
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                typeface = Typeface.DEFAULT_BOLD
                setTextColor(
                    if (highlighted) accent
                    else if (dark) Color.parseColor("#E2E8F0") else Color.parseColor("#334155"),
                )
                setPadding(dp(app, 11f), dp(app, 5f), dp(app, 11f), dp(app, 5f))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(app, 10f).toFloat()
                    setColor(
                        if (highlighted) ((accent and 0x00FFFFFF) or 0x26000000)
                        else if (dark) Color.parseColor("#26FFFFFF") else Color.parseColor("#140F172A"),
                    )
                }
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply {
                    marginStart = dp(app, 8f)
                }
                setOnClickListener { onClick() }
            }
            actions.addView(btn)
        }

        if (item.primaryActionLabel != null && item.primaryActionType != null) {
            addChipButton(item.primaryActionLabel, highlighted = true) {
                handleAction(app, item.primaryActionType, item.primaryActionArg)
            }
        }
        if (item.secondaryActionLabel != null && item.secondaryActionType != null) {
            addChipButton(item.secondaryActionLabel, highlighted = false) {
                handleAction(app, item.secondaryActionType, item.secondaryActionArg)
            }
        }
        addChipButton("隐藏", highlighted = false) {
            collapseExpanded()
            LiquidIslandStore.dismissCurrent(app)
        }
        row.addView(actions)
        return row
    }

    private fun handleAction(app: Context, type: String, arg: String?) {
        collapseExpanded()
        when (type) {
            "laundry_extend" -> {
                if (arg != null) {
                    LaundryTrackerManager.submit(app, LaundryTrackerManager.ACTION_EXTEND, mapOf("id" to arg))
                }
            }
            "laundry_stop" -> {
                if (arg != null) {
                    LaundryTrackerManager.submit(app, LaundryTrackerManager.ACTION_STOP, mapOf("id" to arg))
                }
            }
            "class_skip" -> {
                val start = arg?.toLongOrNull() ?: return
                ClassAutomationManager.submit(app, ClassAutomationManager.SKIP, mapOf("start" to start))
            }
            "class_pause" -> {
                val start = arg?.toLongOrNull() ?: return
                ClassAutomationManager.submit(app, ClassAutomationManager.PAUSE, mapOf("start" to start))
            }
            "dismiss_test" -> {
                ClassAutomationManager.submit(app, ClassAutomationManager.ACTION_DISMISS_TEST_LIVE)
            }
            "dismiss_preview" -> {
                LiquidIslandStore.updateConfig(app, preview = false, notifyFlutter = true)
            }
        }
    }

    private fun openRoute(app: Context, route: String) {
        val intent = Intent(app, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            putExtra(MainActivity.EXTRA_ROUTE, route)
        }
        runCatching { app.startActivity(intent) }
    }

    private fun collapseExpanded() {
        val view = expandedBackdrop ?: return
        expandedBackdrop = null
        expandedCard = null
        expandedItemIds = emptyList()
        expandedRowHolders.clear()
        runCatching { wm?.removeViewImmediate(view) }
    }

    private fun removePill() {
        val view = pillContainer ?: return
        pillContainer = null
        pillIcon = null
        pillLabel = null
        pillBadge = null
        pillParams = null
        runCatching { wm?.removeViewImmediate(view) }
    }

    /** 支持在包含子点击控件的浮卡上拦截竖直上滑手势，流畅收起浮卡。 */
    private class SwipeDismissCardLayout(
        context: Context,
        private val thresholdPx: Int,
        private val onDismiss: () -> Unit,
    ) : LinearLayout(context) {
        private var startX = 0f
        private var startY = 0f

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startX = ev.rawX
                    startY = ev.rawY
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = startY - ev.rawY
                    val dx = abs(ev.rawX - startX)
                    if (dy > thresholdPx && dy > dx * 1.4f) {
                        onDismiss()
                        return true
                    }
                }
            }
            return super.onInterceptTouchEvent(ev)
        }
    }
}
