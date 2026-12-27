package edu.sgu.sgu_box

import android.app.Notification
import android.content.Context
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject

/**
 * 纯本机离线的快递通知监听服务。
 * 仅在用户主动开启系统「通知使用权」后工作，仅过滤淘宝/菜鸟/拼多多/抖音/京东/兔喜与短信中的取件通知。
 */
class PickupNotificationListener : NotificationListenerService() {

    companion object {
        const val PREFS_NAME = "sgu_box_pickup_inbox"
        const val KEY_QUEUE = "captured_queue_v1"
        private const val MAX_QUEUE_SIZE = 60
        private const val DEFAULT_SMS_CACHE_MS = 60_000L
        private val QUEUE_LOCK = Any()

        fun consumeQueue(context: Context): List<Map<String, Any>> = synchronized(QUEUE_LOCK) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_QUEUE, null) ?: return emptyList()
            val results = mutableListOf<Map<String, Any>>()
            try {
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    results.add(
                        mapOf(
                            "pkg" to obj.optString("pkg", ""),
                            "source" to obj.optString("source", ""),
                            "text" to obj.optString("text", ""),
                            "timestamp" to obj.optLong("timestamp", System.currentTimeMillis()),
                        )
                    )
                }
            } catch (_: Exception) {
                // 忽略损坏缓存
            }
            prefs.edit().remove(KEY_QUEUE).apply()
            return results
        }
    }

    @Volatile
    private var cachedDefaultSmsPackage: String? = null

    @Volatile
    private var cachedDefaultSmsAtMs: Long = 0L

    private fun resolveDefaultSmsPackage(): String? {
        val now = System.currentTimeMillis()
        if (now - cachedDefaultSmsAtMs < DEFAULT_SMS_CACHE_MS) {
            return cachedDefaultSmsPackage
        }
        val pkg = runCatching { Telephony.Sms.getDefaultSmsPackage(applicationContext) }.getOrNull()
        cachedDefaultSmsPackage = pkg
        cachedDefaultSmsAtMs = now
        return pkg
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val pkg = sbn.packageName ?: return
        val sourceLabel = PickupMessageFilter.WATCHED_PACKAGES[pkg]
            ?: PickupMessageFilter.resolveNotificationSource(pkg, resolveDefaultSmsPackage())
            ?: return

        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty().trim()
        val text = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            ?.takeIf { it.isNotBlank() }
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty().trim()

        val combined = listOf(title, text).filter { it.isNotBlank() }.joinToString(" ")
        if (!PickupMessageFilter.isExpressNotificationCandidate(combined)) return

        enqueueItem(pkg, sourceLabel, combined, sbn.postTime)
    }

    private fun enqueueItem(pkg: String, source: String, text: String, timestamp: Long) {
        synchronized(QUEUE_LOCK) {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val arr = try {
                JSONArray(prefs.getString(KEY_QUEUE, "[]"))
            } catch (_: Exception) {
                JSONArray()
            }

            val truncated = text.take(260)
            // 简单去重：避免同一条通知更新重复入队
            for (i in 0 until arr.length()) {
                val existing = arr.optJSONObject(i) ?: continue
                if (existing.optString("text") == truncated) return
            }

            val item = JSONObject().apply {
                put("pkg", pkg)
                put("source", source)
                put("text", truncated)
                put("timestamp", timestamp)
            }
            arr.put(item)

            val trimmed = JSONArray()
            val start = (arr.length() - MAX_QUEUE_SIZE).coerceAtLeast(0)
            for (i in start until arr.length()) {
                trimmed.put(arr.get(i))
            }
            prefs.edit().putString(KEY_QUEUE, trimmed.toString()).apply()
        }
    }
}
