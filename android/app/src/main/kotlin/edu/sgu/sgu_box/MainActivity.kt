package edu.sgu.sgu_box

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.CookieManager
import java.io.ByteArrayOutputStream
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.ExecutorService
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val LAUNCHER_CHANNEL = "sgu_box/app_launcher"
        private const val PICKUP_CHANNEL = "sgu_box/pickup_collector"
        private const val CLASS_AUTOMATION_CHANNEL = "sgu_box/class_automation"
        private const val LAUNDRY_TRACKER_CHANNEL = "sgu_box/laundry_tracker"
        private const val NAVIGATION_CHANNEL = "sgu_box/navigation"
        private const val FILE_PICKER_CHANNEL = "sgu_box/file_picker"
        private const val WATER_QR_CHANNEL = "sgu_box/water_qr"
        private const val LOCATION_CHANNEL = "sgu_box/campus_location"
        const val EXTRA_ROUTE = "sgu_box_route"
        private const val WECHAT_PKG = "com.tencent.mm"
        private const val REQ_SMS_PERMISSION = 4021
        private const val REQ_NOTIFICATION_PERMISSION = 4022
        private const val REQ_PICK_FILE = 4023
        private const val REQ_LOCATION_PERMISSION = 4024
        private const val MAX_PICKED_FILE_BYTES = 15 * 1024 * 1024
        private const val FRESH_LOCATION_MAX_AGE_MS = 60_000L
        private const val FRESH_LOCATION_MAX_ACCURACY_M = 80f
        private const val FALLBACK_LOCATION_MAX_AGE_MS = 10 * 60_000L
        private const val LOCATION_TIMEOUT_MS = 8_000L

        private val ioExecutor: ExecutorService = ThreadPoolExecutor(
            2,
            4,
            30L,
            TimeUnit.SECONDS,
            LinkedBlockingQueue(),
        ) { runnable ->
            Thread(runnable, "sgu-box-io").apply { isDaemon = true }
        }.apply {
            allowCoreThreadTimeOut(true)
        }
    }

    private fun runOnActiveUi(block: () -> Unit) {
        runOnUiThread {
            if (!isFinishing && !isDestroyed) {
                runCatching(block)
            }
        }
    }

    private var pendingSmsPermissionResult: MethodChannel.Result? = null
    private var pendingNotifyPermissionResult: MethodChannel.Result? = null
    private var pendingLocationPermissionResult: MethodChannel.Result? = null
    private var pendingFilePickResult: MethodChannel.Result? = null
    private var activeLocationCancel: (() -> Unit)? = null
    private var navigationChannel: MethodChannel? = null
    private var navigationReady: Boolean = false
    private var pendingRoute: String? = null
    private var classChangedCallback: ((Map<String, Any?>) -> Unit)? = null
    private var laundryChangedCallback: ((List<Map<String, Any>>) -> Unit)? = null

    private fun extractAllowedRoute(source: Intent?): String? {
        if (source == null) return null
        if ((source.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            source.removeExtra(EXTRA_ROUTE)
            return null
        }
        val route = sanitizeNotificationRoute(source.getStringExtra(EXTRA_ROUTE))
        if (source.hasExtra(EXTRA_ROUTE)) {
            source.removeExtra(EXTRA_ROUTE)
        }
        return route
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractAllowedRoute(intent)?.let { pendingRoute = it }
        syncPreferredRefreshRate()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val route = extractAllowedRoute(intent) ?: return
        val channel = navigationChannel
        if (navigationReady && channel != null) {
            channel.invokeMethod("navigate", route)
        } else {
            pendingRoute = route
        }
    }

    override fun onResume() {
        super.onResume()
        syncPreferredRefreshRate()
    }

    override fun onStop() {
        super.onStop()
        val appCtx = applicationContext
        ioExecutor.execute {
            TodayTimetableWidgetProvider.requestUpdate(appCtx)
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        syncPreferredRefreshRate()
    }

    /**
     * 向系统请求当前物理分辨率下的最高刷新率（如 120Hz/144Hz），
     * 避免部分国产高刷 ROM 对非白名单 Flutter 应用默认锁 60Hz；
     * 省电模式下归零交回系统调度，折叠屏/分辨率变更后自动按当前屏幕重新匹配。
     */
    private fun syncPreferredRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        runCatching {
            val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
            val params = window.attributes
            if (powerManager?.isPowerSaveMode == true) {
                if (params.preferredDisplayModeId != 0) {
                    params.preferredDisplayModeId = 0
                    window.attributes = params
                }
                return
            }

            val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return

            val currentMode = activeDisplay.mode
            val bestMode = activeDisplay.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: return

            val targetModeId = if (bestMode.refreshRate > 60.5f) bestMode.modeId else 0
            if (params.preferredDisplayModeId != targetModeId) {
                params.preferredDisplayModeId = targetModeId
                window.attributes = params
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LAUNCHER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openWeChatScan" -> result.success(openWeChatScan())
                    "verifyUpdatePackage" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val version = call.argument<String>("version").orEmpty()
                        ioExecutor.execute {
                            val valid = try {
                                applicationContext.verifyUpdatePackage(path, version)
                            } catch (_: Exception) {
                                false
                            }
                            runOnActiveUi { result.success(valid) }
                        }
                    }
                    "openTaobaoIdentityCode" -> {
                        val url = call.argument<String>("url") ?: ""
                        result.success(openTaobaoIdentityCode(url))
                    }
                    "openPackages" -> {
                        @Suppress("UNCHECKED_CAST")
                        val packages = call.argument<List<String>>("packages") ?: emptyList()
                        result.success(openPackages(packages))
                    }
                    "getWebViewCookies" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            result.success(CookieManager.getInstance().getCookie(url))
                        } catch (_: Exception) {
                            result.error("COOKIE_READ", "暂时无法读取登录状态", null)
                        }
                    }
                    "syncPddCookies" -> {
                        @Suppress("UNCHECKED_CAST")
                        val extra = call.argument<Map<String, String>>("extraCookies") ?: emptyMap()
                        result.success(syncPddCookies(extra))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PICKUP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isNotificationListenerEnabled" -> result.success(isNotificationListenerEnabled())
                    "openNotificationListenerSettings" -> {
                        result.success(openNotificationListenerSettings())
                    }
                    "consumeCapturedNotifications" -> {
                        result.success(PickupNotificationListener.consumeQueue(applicationContext))
                    }
                    "hasSmsPermission" -> result.success(hasSmsPermission())
                    "requestSmsPermission" -> requestSmsPermission(result)
                    "readRecentSms" -> {
                        val days = call.argument<Int>("days") ?: 7
                        readRecentExpressSmsAsync(days, result)
                    }
                    else -> result.notImplemented()
                }
            }

        val classroom = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CLASS_AUTOMATION_CHANNEL)
        val onClassChanged: (Map<String, Any?>) -> Unit = { classroom.invokeMethod("status", it) }
        classChangedCallback = onClassChanged
        ClassAutomationManager.onChanged = onClassChanged
        classroom.setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasDndAccess" -> result.success(hasDndAccess())
                    "openDndSettings" -> result.success(openDndSettings())
                    "hasNotificationPermission" -> result.success(hasNotificationPermission())
                    "requestNotificationPermission" -> requestNotificationPermission(result)
                    "openExactSettings" -> {
                        val opened = Build.VERSION.SDK_INT >= 31 && runCatching {
                            startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                Uri.parse("package:$packageName")))
                        }.isSuccess
                        result.success(opened || openAppSettings())
                    }
                    "openAppSettings" -> result.success(openAppSettings())
                    "openLiveUpdateSettings" -> result.success(openLiveUpdateSettings())
                    "pinTodayTimetableWidget" -> result.success(pinTodayTimetableWidget())
                    "hasOverlayPermission" -> result.success(LiquidIslandStore.canDrawOverlays(applicationContext))
                    "openOverlaySettings" -> result.success(openOverlaySettings())
                    "updateIslandConfig" -> {
                        val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        val mode = (args["mode"] as? String)?.let { IslandStyleMode.fromKey(it) }
                        val offsetX = (args["offsetX"] as? Number)?.toInt()
                        val offsetY = (args["offsetY"] as? Number)?.toInt()
                        val scale = (args["scale"] as? Number)?.toInt()
                        val preview = args["preview"] as? Boolean
                        val cfg = LiquidIslandStore.updateConfig(
                            applicationContext,
                            mode = mode,
                            offsetXdp = offsetX,
                            offsetYdp = offsetY,
                            scalePercent = scale,
                            preview = preview,
                        )
                        // 模式切换时立即重刷课表与洗衣通知，保证系统超级岛与液态悬浮胶囊互斥无重叠
                        if (mode != null) {
                            ClassAutomationManager.submit(applicationContext, "refresh")
                            LaundryTrackerManager.submit(applicationContext, "getActive")
                        }
                        result.success(cfg.toMap(LiquidIslandStore.canDrawOverlays(applicationContext)))
                    }
                    "syncSchedule", "refresh", "skip", "pause", "resumeToday",
                    "sendTestLiveUpdate", "dismissTestLiveUpdate" -> {
                        val action = when (call.method) {
                            "skip" -> ClassAutomationManager.SKIP
                            "pause" -> ClassAutomationManager.PAUSE
                            "dismissTestLiveUpdate" -> ClassAutomationManager.ACTION_DISMISS_TEST_LIVE
                            else -> call.method
                        }
                        val appCtx = applicationContext
                        val shouldRefreshWidget = call.method == "syncSchedule" || call.method == "refresh"
                        ClassAutomationManager.submit(
                            appCtx, action, call.arguments as? Map<*, *> ?: emptyMap<Any, Any>(),
                        ) { status ->
                            if (shouldRefreshWidget) {
                                ioExecutor.execute {
                                    TodayTimetableWidgetProvider.requestUpdate(appCtx)
                                }
                                TodayTimetableWidgetProvider.scheduleDeferredUpdate(appCtx)
                            }
                            if (isFinishing || isDestroyed) return@submit
                            if (status == null) {
                                result.error("SCHEDULE", "调度失败", null)
                            } else if (call.method == "sendTestLiveUpdate") {
                                result.success(status["testSent"] == true)
                            } else {
                                result.success(true)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        val laundryChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LAUNDRY_TRACKER_CHANNEL)
        val onLaundryChanged: (List<Map<String, Any>>) -> Unit = { laundryChannel.invokeMethod("tasksChanged", it) }
        laundryChangedCallback = onLaundryChanged
        LaundryTrackerManager.onChanged = onLaundryChanged
        laundryChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start", "calibrate", "extend", "stop", "getActive" -> {
                    LaundryTrackerManager.submit(
                        applicationContext,
                        call.method,
                        call.arguments as? Map<*, *> ?: emptyMap<Any, Any>(),
                    ) { op ->
                        if (isFinishing || isDestroyed) return@submit
                        if (op.ok) {
                            result.success(op.tasks)
                        } else {
                            result.error(op.errorCode ?: "LAUNDRY_ERROR", "洗衣追踪操作失败", null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        val navChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NAVIGATION_CHANNEL)
        navigationChannel = navChannel
        navigationReady = false
        navChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialRoute" -> {
                    navigationReady = true
                    val route = pendingRoute
                    pendingRoute = null
                    result.success(route)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FILE_PICKER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFile" -> openDocumentPicker(result)
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sgu_box/timetable_ocr")
            .setMethodCallHandler { call, result ->
                if (call.method == "recognize") {
                    TimetableOcr.recognize(call.argument<String>("path").orEmpty(), result)
                } else result.notImplemented()
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WATER_QR_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "decodeQrImage" -> decodeQrImage(call, result)
                    "hasCameraPermission" -> result.success(hasCameraPermission())
                    "openAppSettings" -> result.success(openAppSettings())
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCATION_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasLocationPermission" -> result.success(hasLocationPermission())
                    "requestLocationPermission" -> requestLocationPermission(result)
                    "getCurrentLocation" -> getCurrentLocation(result)
                    "openAppSettings" -> result.success(openAppSettings())
                    else -> result.notImplemented()
                }
            }
    }

    private fun decodeQrImage(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path").orEmpty()
        if (path.isEmpty() || !File(path).isFile) {
            result.error("QR_DECODE_FAILED", "找不到所选照片", null)
            return
        }
        val activityRef = WeakReference(this)
        ioExecutor.execute {
            try {
                val texts = QuzhiQrDecoder.decodeFile(path)
                activityRef.get()?.runOnActiveUi { result.success(texts) }
            } catch (e: Exception) {
                activityRef.get()?.runOnActiveUi {
                    result.error("QR_DECODE_FAILED", e.message ?: "照片解码失败", null)
                }
            }
        }
    }

    private fun hasCameraPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this, Manifest.permission.CAMERA,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun openAppSettings(): Boolean {
        return try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName"),
            )
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openLiveUpdateSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= 36) {
            val opened = runCatching {
                val intent = Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                }
                startActivity(intent)
            }.isSuccess
            if (opened) return true
        }
        return openAppSettings()
    }

    /**
     * 调用系统官方 AppWidgetManager.requestPinAppWidget 唤起「添加到桌面」确认弹窗。
     * 返回 "requested" 表示系统桌面已受理弹窗请求；"unsupported" 表示当前系统/桌面不支持。
     */
    private fun pinTodayTimetableWidget(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return "unsupported"
        }
        val manager = AppWidgetManager.getInstance(this) ?: return "unsupported"
        val supported = runCatching { manager.isRequestPinAppWidgetSupported }.getOrDefault(false)
        if (!supported) {
            return "unsupported"
        }
        val provider = ComponentName(this, TodayTimetableWidgetProvider::class.java)
        val requested = runCatching {
            manager.requestPinAppWidget(provider, null, null)
        }.getOrDefault(false)
        return if (requested) "requested" else "unsupported"
    }

    private fun openOverlaySettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val opened = runCatching {
                val intent = Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:$packageName"),
                )
                startActivity(intent)
            }.isSuccess
            if (opened) return true
        }
        return openAppSettings()
    }

    private fun isNotificationListenerEnabled(): Boolean {
        val flat = Settings.Secure.getString(
            contentResolver,
            "enabled_notification_listeners"
        ) ?: return false
        return flat.split(':').any { it.contains(packageName) }
    }

    private fun openNotificationListenerSettings(): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun hasSmsPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_SMS
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestSmsPermission(result: MethodChannel.Result) {
        if (hasSmsPermission()) {
            result.success(true)
            return
        }
        pendingSmsPermissionResult?.success(false)
        pendingSmsPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_SMS),
            REQ_SMS_PERMISSION
        )
    }

    private fun hasLocationPermission(): Boolean {
        val fine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        return fine || coarse
    }

    private fun hasFineLocationPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestLocationPermission(result: MethodChannel.Result) {
        if (hasLocationPermission()) {
            result.success(true)
            return
        }
        pendingLocationPermissionResult?.success(false)
        pendingLocationPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ),
            REQ_LOCATION_PERMISSION
        )
    }

    private fun locationAgeMs(location: Location): Long {
        val elapsedNanos = location.elapsedRealtimeNanos
        if (elapsedNanos > 0L) {
            return ((SystemClock.elapsedRealtimeNanos() - elapsedNanos) / 1_000_000L)
                .coerceAtLeast(0L)
        }
        return (System.currentTimeMillis() - location.time).coerceAtLeast(0L)
    }

    private fun locationToMap(location: Location): Map<String, Any> {
        val accuracy = if (location.hasAccuracy()) location.accuracy.toDouble() else 50.0
        val timestampMs = if (location.time > 0L) location.time else System.currentTimeMillis()
        return mapOf(
            "lat" to location.latitude,
            "lng" to location.longitude,
            "accuracy" to accuracy,
            "timestampMs" to timestampMs,
        )
    }

    @SuppressLint("MissingPermission")
    private fun getCurrentLocation(result: MethodChannel.Result) {
        if (!hasLocationPermission()) {
            result.error("PERMISSION_DENIED", "未授予定位权限", null)
            return
        }

        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (lm == null) {
            result.error("LOCATION_UNAVAILABLE", "当前设备不支持定位服务", null)
            return
        }

        val hasFine = hasFineLocationPermission()
        val candidateProviders = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                add(LocationManager.FUSED_PROVIDER)
            }
            if (hasFine) {
                add(LocationManager.GPS_PROVIDER)
            }
            add(LocationManager.NETWORK_PROVIDER)
        }.filter { provider ->
            runCatching { lm.isProviderEnabled(provider) }.getOrDefault(false)
        }

        if (candidateProviders.isEmpty()) {
            result.error("LOCATION_DISABLED", "请先开启系统定位服务", null)
            return
        }

        var bestFresh: Location? = null
        var bestFallback: Location? = null
        for (provider in candidateProviders) {
            val cached = runCatching { lm.getLastKnownLocation(provider) }.getOrNull() ?: continue
            val age = locationAgeMs(cached)
            val acc = if (cached.hasAccuracy()) cached.accuracy else Float.MAX_VALUE
            if (age <= FRESH_LOCATION_MAX_AGE_MS && acc <= FRESH_LOCATION_MAX_ACCURACY_M) {
                val prevAcc = bestFresh?.let { if (it.hasAccuracy()) it.accuracy else Float.MAX_VALUE } ?: Float.MAX_VALUE
                if (acc < prevAcc) {
                    bestFresh = cached
                }
            }
            if (age <= FALLBACK_LOCATION_MAX_AGE_MS) {
                val prevAcc = bestFallback?.let { if (it.hasAccuracy()) it.accuracy else Float.MAX_VALUE } ?: Float.MAX_VALUE
                if (bestFallback == null || acc < prevAcc) {
                    bestFallback = cached
                }
            }
        }

        if (bestFresh != null) {
            result.success(locationToMap(bestFresh))
            return
        }

        // 取消前一次尚未完成的定位请求，避免重叠回调或资源泄漏
        activeLocationCancel?.invoke()

        val settled = AtomicBoolean(false)
        val mainHandler = Handler(Looper.getMainLooper())
        val cleanupActions = mutableListOf<() -> Unit>()

        fun finishWithCleanup(block: () -> Unit) {
            if (!settled.compareAndSet(false, true)) return
            mainHandler.removeCallbacksAndMessages(null)
            for (action in cleanupActions) {
                runCatching(action)
            }
            cleanupActions.clear()
            activeLocationCancel = null
            block()
        }

        val timeoutRunnable = Runnable {
            finishWithCleanup {
                if (bestFallback != null) {
                    result.success(locationToMap(bestFallback))
                } else {
                    result.error("LOCATION_TIMEOUT", "定位超时，请移步室外重试", null)
                }
            }
        }

        activeLocationCancel = {
            if (settled.compareAndSet(false, true)) {
                mainHandler.removeCallbacks(timeoutRunnable)
                for (action in cleanupActions) {
                    runCatching(action)
                }
                cleanupActions.clear()
                result.error("LOCATION_CANCELLED", "定位请求已取消", null)
            }
        }

        val requestProviders = candidateProviders
        val remainingCallbacks = java.util.concurrent.atomic.AtomicInteger(0)

        var startedCount = 0
        for (provider in requestProviders) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val signal = CancellationSignal()
                val started = runCatching {
                    remainingCallbacks.incrementAndGet()
                    lm.getCurrentLocation(provider, signal, mainExecutor) { loc ->
                        if (loc != null) {
                            finishWithCleanup {
                                result.success(locationToMap(loc))
                            }
                        } else if (remainingCallbacks.decrementAndGet() <= 0) {
                            finishWithCleanup {
                                if (bestFallback != null) {
                                    result.success(locationToMap(bestFallback))
                                } else {
                                    result.error("LOCATION_UNAVAILABLE", "未能获取当前位置，请移步室外重试", null)
                                }
                            }
                        }
                    }
                }.isSuccess
                if (started) {
                    startedCount++
                    cleanupActions.add { signal.cancel() }
                } else {
                    remainingCallbacks.decrementAndGet()
                }
            } else {
                val listener = object : LocationListener {
                    override fun onLocationChanged(loc: Location) {
                        finishWithCleanup {
                            result.success(locationToMap(loc))
                        }
                    }

                    @Deprecated("Deprecated in Java")
                    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
                    override fun onProviderEnabled(provider: String) {}
                    override fun onProviderDisabled(provider: String) {}
                }
                @Suppress("DEPRECATION")
                val started = runCatching {
                    lm.requestSingleUpdate(provider, listener, Looper.getMainLooper())
                }.isSuccess
                if (started) {
                    startedCount++
                    remainingCallbacks.incrementAndGet()
                    cleanupActions.add { lm.removeUpdates(listener) }
                }
            }
        }

        if (startedCount == 0) {
            finishWithCleanup {
                if (bestFallback != null) {
                    result.success(locationToMap(bestFallback))
                } else {
                    result.error("LOCATION_UNAVAILABLE", "无法启动定位服务", null)
                }
            }
            return
        }

        mainHandler.postDelayed(timeoutRunnable, LOCATION_TIMEOUT_MS)
    }

    override fun onDestroy() {
        if (ClassAutomationManager.onChanged === classChangedCallback) {
            ClassAutomationManager.onChanged = null
        }
        classChangedCallback = null
        if (LaundryTrackerManager.onChanged === laundryChangedCallback) {
            LaundryTrackerManager.onChanged = null
        }
        laundryChangedCallback = null
        navigationReady = false
        navigationChannel = null
        runCatching { activeLocationCancel?.invoke() }
        activeLocationCancel = null
        runCatching { pendingSmsPermissionResult?.success(false) }
        pendingSmsPermissionResult = null
        runCatching { pendingNotifyPermissionResult?.success(false) }
        pendingNotifyPermissionResult = null
        runCatching { pendingLocationPermissionResult?.success(false) }
        pendingLocationPermissionResult = null
        runCatching { pendingFilePickResult?.success(null) }
        pendingFilePickResult = null
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun openDocumentPicker(result: MethodChannel.Result) {
        pendingFilePickResult?.success(null)
        pendingFilePickResult = result
        try {
            // 使用 */* 以兼容微信/QQ/各厂商文件管理器对 .ics/.xls/.xlsx 缺失 MIME 的场景，
            // 具体扩展名与文件魔数由 Dart 层精准校验。
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            }
            startActivityForResult(intent, REQ_PICK_FILE)
        } catch (e: Exception) {
            pendingFilePickResult = null
            result.error("PICKER_UNAVAILABLE", e.message ?: "无法打开系统文件选择器", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PICK_FILE) return

        val callback = pendingFilePickResult ?: return
        pendingFilePickResult = null

        val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            callback.success(null)
            return
        }

        val resolver = applicationContext.contentResolver
        val activityRef = WeakReference(this)
        ioExecutor.execute {
            try {
                val displayName = resolveDocumentName(resolver, uri)
                val bytes = readUriBytesWithLimit(resolver, uri, MAX_PICKED_FILE_BYTES)
                activityRef.get()?.runOnActiveUi {
                    if (bytes == null) {
                        callback.error("FILE_TOO_LARGE", "所选文件超过 15 MB，请选择课表文件后重试", null)
                    } else {
                        callback.success(
                            mapOf(
                                "name" to displayName,
                                "bytes" to bytes,
                            )
                        )
                    }
                }
            } catch (e: Exception) {
                activityRef.get()?.runOnActiveUi {
                    callback.error("READ_FAILED", e.message ?: "读取文件失败", null)
                }
            }
        }
    }

    private fun resolveDocumentName(resolver: ContentResolver, uri: Uri): String {
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            val name = cursor.getString(idx)
                            if (!name.isNullOrBlank()) return name
                        }
                    }
                }
        } catch (_: Exception) {
            // 忽略并降级使用 URI 末尾段名
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "timetable_file"
    }

    private fun readUriBytesWithLimit(resolver: ContentResolver, uri: Uri, maxBytes: Int): ByteArray? {
        resolver.openInputStream(uri)?.use { input ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(16 * 1024)
            var total = 0
            while (true) {
                val n = input.read(buffer)
                if (n <= 0) break
                total += n
                if (total > maxBytes) return null
                out.write(buffer, 0, n)
            }
            return out.toByteArray()
        }
        throw IllegalStateException("无法打开所选文件流")
    }

    private fun hasDndAccess(): Boolean {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return nm.isNotificationPolicyAccessGranted
    }

    private fun openDndSettings(): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun hasNotificationPermission(): Boolean {
        if (!NotificationManagerCompat.from(this).areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (hasNotificationPermission()) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(NotificationManagerCompat.from(this).areNotificationsEnabled())
            return
        }
        pendingNotifyPermissionResult?.success(false)
        pendingNotifyPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQ_NOTIFICATION_PERMISSION
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_SMS_PERMISSION) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingSmsPermissionResult?.success(granted)
            pendingSmsPermissionResult = null
        } else if (requestCode == REQ_NOTIFICATION_PERMISSION) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED &&
                NotificationManagerCompat.from(this).areNotificationsEnabled()
            pendingNotifyPermissionResult?.success(granted)
            pendingNotifyPermissionResult = null
        } else if (requestCode == REQ_LOCATION_PERMISSION) {
            val granted = grantResults.any { it == PackageManager.PERMISSION_GRANTED }
            pendingLocationPermissionResult?.success(granted)
            pendingLocationPermissionResult = null
        }
    }

    private fun readRecentExpressSmsAsync(days: Int, result: MethodChannel.Result) {
        if (!hasSmsPermission()) {
            result.success(emptyList<Map<String, Any>>())
            return
        }
        val appContext = applicationContext
        val activityRef = WeakReference(this)
        ioExecutor.execute {
            val items = readRecentExpressSms(appContext, days)
            activityRef.get()?.runOnActiveUi {
                result.success(items)
            }
        }
    }

    private fun readRecentExpressSms(appContext: Context, days: Int): List<Map<String, Any>> {
        val safeDays = days.coerceIn(1, 30)
        val cutoff = System.currentTimeMillis() - safeDays.toLong() * 24L * 60L * 60L * 1000L
        val results = mutableListOf<Map<String, Any>>()

        val uri = Uri.parse("content://sms/inbox")
        val projection = arrayOf("body", "date")
        val selection = "date >= ?"
        val selectionArgs = arrayOf(cutoff.toString())

        try {
            appContext.contentResolver.query(uri, projection, selection, selectionArgs, "date DESC")?.use { cursor ->
                val bodyIdx = cursor.getColumnIndex("body")
                val dateIdx = cursor.getColumnIndex("date")
                while (cursor.moveToNext() && results.size < 100) {
                    val body = if (bodyIdx >= 0) cursor.getString(bodyIdx).orEmpty().trim() else ""
                    val ts = if (dateIdx >= 0) cursor.getLong(dateIdx) else System.currentTimeMillis()
                    if (!PickupMessageFilter.isExpressSmsCandidate(body)) continue
                    results.add(
                        mapOf(
                            "source" to "短信",
                            "text" to body.take(260),
                            "timestamp" to ts,
                        )
                    )
                }
            }
        } catch (_: Exception) {
            // 某些定制 ROM 拒绝读取时安全降级为空列表
        }
        return results
    }

    private fun openWeChatScan(): String {
        val launchIntent = packageManager.getLaunchIntentForPackage(WECHAT_PKG)
            ?: return "not_installed"

        // 优先尝试微信桌面快捷方式直达「扫一扫」
        try {
            val scanIntent = Intent(Intent.ACTION_MAIN).apply {
                setClassName(WECHAT_PKG, "com.tencent.mm.ui.LauncherUI")
                putExtra("LauncherUI.From.Scaner.Shortcut", true)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
            startActivity(scanIntent)
            return "scan"
        } catch (_: Exception) {
            // 部分系统/新版微信拦截直达 Activity 时，自动降级拉起微信主界面
        }

        return try {
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(launchIntent)
            "app"
        } catch (_: Exception) {
            "failed"
        }
    }

    private fun openPackages(packages: List<String>): String? {
        for (pkg in packages) {
            val launchIntent = packageManager.getLaunchIntentForPackage(pkg) ?: continue
            try {
                launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(launchIntent)
                return pkg
            } catch (_: Exception) {
                continue
            }
        }
        return null
    }

    /**
     * 淘宝内置菜鸟驿站身份码直达（参考 gcy2255/identity_code 真机实测路径）：
     * 显式拉起淘宝导出的内置浏览器 Activity（com.taobao.browser.BrowserActivity），
     * 加载 m-end-identity-code/home?x-ssr=true&skeleton=true&forceThemis=true 跳过首页直达身份码页。
     */
    private fun openTaobaoIdentityCode(url: String): String {
        val taobaoPkg = "com.taobao.taobao"
        val target = url.ifBlank {
            "https://pages-fast.m.taobao.com/wow/z/uniapp/1100410/last-mile-fe/m-end-identity-code/home" +
                "?x-ssr=true&skeleton=true&forceThemis=true"
        }

        try {
            val explicit = Intent(Intent.ACTION_VIEW, Uri.parse(target)).apply {
                component = ComponentName(taobaoPkg, "com.taobao.browser.BrowserActivity")
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                )
            }
            startActivity(explicit)
            return "direct"
        } catch (_: Exception) {}

        val fallbacks = listOf(
            target,
            "taobao://pages-fast.m.taobao.com/wow/z/uniapp/1100410/last-mile-fe/m-end-identity-code/home",
        )
        for (uriStr in fallbacks) {
            try {
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uriStr)).apply {
                    setPackage(taobaoPkg)
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP
                    )
                }
                if (intent.resolveActivity(packageManager) != null) {
                    startActivity(intent)
                    return "direct"
                }
            } catch (_: Exception) {}
        }

        return if (openPackages(listOf(taobaoPkg)) != null) "app" else "failed"
    }

    /**
     * 同步拼多多多域名登录态 Cookie（解决 m.pinduoduo.net 页面向 api.pinduoduo.com 发起
     * 跨站 POST 请求时，Android WebView 因跨站与 SameSite=Lax 默认策略丢弃 PDDAccessToken
     * 导致接口返回 40001 并自动回退登录页的死循环问题）。
     */
    private fun syncPddCookies(extraCookies: Map<String, String>): Map<String, Any> {
        val cm = try {
            CookieManager.getInstance()
        } catch (_: Exception) {
            return mapOf("hasToken" to false, "syncedCount" to 0)
        }
        cm.setAcceptCookie(true)

        val authKeys = listOf(
            "PDDAccessToken",
            "pdd_user_id",
            "pdd_user_uin",
            "api_uid",
            "ETag",
        )
        val sourceUrls = listOf(
            "https://m.pinduoduo.net/",
            "https://api.pinduoduo.com/",
            "https://mdkd.pinduoduo.com/",
            "https://mobile.yangkeduo.com/",
        )

        val collected = LinkedHashMap<String, String>()
        val existingByUrl = HashMap<String, Map<String, String>>()

        for (url in sourceUrls) {
            val raw = try {
                cm.getCookie(url).orEmpty()
            } catch (_: Exception) {
                ""
            }
            val parsed = parseCookieHeader(raw)
            existingByUrl[url] = parsed
            for (key in authKeys) {
                if (collected.containsKey(key)) continue
                val value = parsed[key]
                if (!value.isNullOrBlank() && value != "null" && value != "undefined") {
                    collected[key] = value
                }
            }
        }

        // 兜底合并来自 JS document.cookie / localStorage 的有效凭证
        for (key in authKeys) {
            if (collected.containsKey(key)) continue
            val value = extraCookies[key]?.trim()
            if (!value.isNullOrBlank() && value != "null" && value != "undefined") {
                collected[key] = value
            }
        }

        val hasToken = !collected["PDDAccessToken"].isNullOrBlank()
        if (!hasToken) {
            try {
                cm.flush()
            } catch (_: Exception) {}
            return mapOf("hasToken" to false, "syncedCount" to 0)
        }

        val targets = listOf(
            Pair("https://api.pinduoduo.com/", ".pinduoduo.com"),
            Pair("https://mdkd.pinduoduo.com/", ".pinduoduo.com"),
            Pair("https://m.pinduoduo.net/", ".pinduoduo.net"),
            Pair("https://mobile.yangkeduo.com/", ".yangkeduo.com"),
        )

        var syncedCount = 0
        for ((targetUrl, domain) in targets) {
            val existing = existingByUrl[targetUrl].orEmpty()
            val forceCrossSiteAttrs = targetUrl.contains("api.pinduoduo.com")
            for ((key, value) in collected) {
                if (!forceCrossSiteAttrs && existing[key] == value) continue
                val cookieLine =
                    "$key=$value; Path=/; Domain=$domain; Max-Age=2592000; Secure; SameSite=None"
                try {
                    cm.setCookie(targetUrl, cookieLine)
                    syncedCount++
                } catch (_: Exception) {}
            }
        }

        try {
            cm.flush()
        } catch (_: Exception) {}

        return mapOf(
            "hasToken" to true,
            "syncedCount" to syncedCount,
        )
    }

    private fun parseCookieHeader(raw: String): Map<String, String> {
        if (raw.isBlank()) return emptyMap()
        val map = LinkedHashMap<String, String>()
        for (segment in raw.split(';')) {
            val idx = segment.indexOf('=')
            if (idx <= 0) continue
            val k = segment.substring(0, idx).trim()
            val v = segment.substring(idx + 1).trim()
            if (k.isNotEmpty() && v.isNotEmpty()) {
                map[k] = v
            }
        }
        return map
    }
}
