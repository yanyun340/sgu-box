package edu.sgu.sgu_box

import android.content.Intent
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val LAUNCHER_CHANNEL = "sgu_box/app_launcher"
        private const val WECHAT_PKG = "com.tencent.mm"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LAUNCHER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openWeChatScan" -> result.success(openWeChatScan())
                    "openPackages" -> {
                        @Suppress("UNCHECKED_CAST")
                        val packages = call.argument<List<String>>("packages") ?: emptyList()
                        result.success(openPackages(packages))
                    }
                    "getWebViewCookies" -> {
                        val url = call.argument<String>("url") ?: ""
                        val cookies = try {
                            CookieManager.getInstance().getCookie(url)
                        } catch (_: Exception) {
                            null
                        }
                        result.success(cookies)
                    }
                    else -> result.notImplemented()
                }
            }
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
}
