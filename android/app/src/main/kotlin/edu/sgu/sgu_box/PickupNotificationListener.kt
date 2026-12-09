package edu.sgu.sgu_box

import android.app.Notification
import android.content.Context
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
        private val QUEUE_LOCK = Any()

        private val WATCHED_PACKAGES = mapOf(
            "com.taobao.taobao" to "淘宝",
            "com.cainiao.wireless" to "菜鸟驿站",
            "com.xunmeng.pinduoduo" to "拼多多",
            "com.ss.android.ugc.aweme" to "抖音",
            "com.jingdong.app.mall" to "京东",
            "com.eg.android.AlipayGphone" to "支付宝/兔喜",
            "com.android.mms" to "短信",
            "com.google.android.apps.messaging" to "短信",
            "com.miui.sms" to "短信",
        )

        private val EXPRESS_KEYWORDS = Regex(
            "取件码|提货码|取货码|取件编号|开箱码|取件密码|开箱密码|货架|驿站|菜鸟|丰巢|兔喜|多多买菜|自提点|快递柜|已到达|待取件|包裹"
        )
        private val SENSITIVE_EXCLUDE_KEYWORDS = Regex(
            "验证码|动态码|校验码|动态密码|登录密码|支付密码|交易密码|银行|余额|扣款|转账|尾号"
        )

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

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val pkg = sbn.packageName ?: return
        val sourceLabel = WATCHED_PACKAGES[pkg] ?: return

        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty().trim()
        val text = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            ?.takeIf { it.isNotBlank() }
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty().trim()

        val combined = listOf(title, text).filter { it.isNotBlank() }.joinToString(" ")
        if (combined.length < 6) return
        if (SENSITIVE_EXCLUDE_KEYWORDS.containsMatchIn(combined)) return
        if (!EXPRESS_KEYWORDS.containsMatchIn(combined)) return

        enqueueItem(pkg, sourceLabel, combined, sbn.postTime)
    }

    private fun enqueueItem(pkg: String, source: String, text: String, timestamp: Long) =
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
