package edu.sgu.sgu_box

/**
 * 纯 Kotlin 快递取件码短信与通知过滤规则（供 MainActivity 与 PickupNotificationListener 共用）。
 * 将敏感金融词中的「尾号」限定在金融语境，避免误杀「您尾号1234的包裹已到菜鸟驿站」类真实取件短信。
 */
internal object PickupMessageFilter {
    val WATCHED_PACKAGES: Map<String, String> = mapOf(
        "com.taobao.taobao" to "淘宝",
        "com.cainiao.wireless" to "菜鸟驿站",
        "com.xunmeng.pinduoduo" to "拼多多",
        "com.ss.android.ugc.aweme" to "抖音",
        "com.jingdong.app.mall" to "京东",
        "com.eg.android.AlipayGphone" to "支付宝/兔喜",
        "com.android.mms" to "短信",
        "com.google.android.apps.messaging" to "短信",
        "com.miui.sms" to "短信",
        "com.coloros.mms" to "短信",
        "com.oplus.mms" to "短信",
        "com.vivo.message" to "短信",
        "com.huawei.mms" to "短信",
        "com.hihonor.mms" to "短信",
        "com.samsung.android.messaging" to "短信",
    )

    val SMS_EXPRESS_KEYWORDS = Regex(
        "取件码|提货码|取货码|取件编号|开箱码|取件密码|开箱密码|货架|驿站|菜鸟|丰巢|兔喜|多多买菜|快递|包裹|自提|待取件",
    )

    val NOTIFICATION_EXPRESS_KEYWORDS = Regex(
        "取件码|提货码|取货码|取件编号|开箱码|取件密码|开箱密码|货架|驿站|菜鸟|丰巢|兔喜|多多买菜|自提点|自提|快递柜|快递|已到达|待取件|包裹",
    )

    val SENSITIVE_EXCLUDE_KEYWORDS = Regex(
        "验证码|动态码|校验码|动态密码|登录密码|支付密码|交易密码|银行|余额|扣款|转账|" +
            "信用卡|储蓄卡|借记卡|" +
            "银行卡尾号|(?:信用卡|储蓄卡|借记卡|账户)尾号|" +
            "尾号\\s*\\d{4}\\s*的?(?:银行卡|信用卡|储蓄卡|借记卡|账户)",
    )

    fun resolveNotificationSource(pkg: String, defaultSmsPackage: String?): String? {
        WATCHED_PACKAGES[pkg]?.let { return it }
        if (!defaultSmsPackage.isNullOrBlank() && pkg == defaultSmsPackage) {
            return "短信"
        }
        return null
    }

    fun isExpressSmsCandidate(text: String): Boolean {
        val trimmed = text.trim()
        if (trimmed.length < 6) return false
        if (SENSITIVE_EXCLUDE_KEYWORDS.containsMatchIn(trimmed)) return false
        return SMS_EXPRESS_KEYWORDS.containsMatchIn(trimmed)
    }

    fun isExpressNotificationCandidate(text: String): Boolean {
        val trimmed = text.trim()
        if (trimmed.length < 6) return false
        if (SENSITIVE_EXCLUDE_KEYWORDS.containsMatchIn(trimmed)) return false
        return NOTIFICATION_EXPRESS_KEYWORDS.containsMatchIn(trimmed)
    }
}
