package edu.sgu.sgu_box

import org.junit.Assert.*
import org.junit.Test

class PickupMessageFilterTest {
    @Test
    fun realPickupSmsWithTailNumberIsNotExcluded() {
        val validSamples = listOf(
            "【菜鸟驿站】您尾号1234的包裹已到达韶关学院北门菜鸟驿站，请凭取件码 12-3-4056 取件。",
            "您尾号1234的包裹已到菜鸟，取件码12-3-4567",
            "您尾号 1234 的包裹已到菜鸟，取件码 12-3-4567",
            "【丰巢】您尾号8899的顺丰快递已存入丰巢快递柜，取件码 823456。",
            "【兔喜生活】尾号0521快递已到香樟苑驿站，货架号 A-08-231，请尽快自提。",
            "【中通快递】您的包裹（运单尾号7788）已到达南区驿站，提货码 5-2-1088",
            "【多多买菜】您手机尾号3344的包裹待取件，取货码 667788",
        )
        for (sample in validSamples) {
            assertTrue("SMS 应放行真实取件短信: $sample", PickupMessageFilter.isExpressSmsCandidate(sample))
            assertTrue("通知监听应放行真实取件通知: $sample", PickupMessageFilter.isExpressNotificationCandidate(sample))
        }
    }

    @Test
    fun financialAndAuthMessagesAreExcluded() {
        val sensitiveSamples = listOf(
            "【招商银行】您尾号1234的信用卡消费50.00元，快递代付成功",
            "【中国银联】您银行卡尾号5678发生交易，取件服务扣款2.00元",
            "【支付提醒】您尾号8888储蓄卡余额充足，包裹保价已生效",
            "【账单通知】您尾号 4321 的账户发生变动，快递运费已退回",
            "您尾号 1234 的账户已变动，取件码 12-3-4567",
            "您的账户尾号1234已变动，取件码 12-3-4567",
            "您的信用卡账单已生成，金额500元，包裹取件码 12-3-4567",
            "【中国邮政】您申请的信用卡已到达菜鸟驿站，取件码 12-3-4567",
            "您的借记卡消费提醒，快递取件码 12-3-4567",
            "您的储蓄卡账单已生成，包裹取件码 12-3-4567",
            "【账户安全】信用卡尾号9012已绑定快递驿站自动代扣",
            "【菜鸟】您的验证码为 654321，用于登录驿站账号",
            "【快递服务】请勿泄露您的支付密码 123456",
        )
        for (sample in sensitiveSamples) {
            assertFalse("SMS 应排除金融/敏感短信: $sample", PickupMessageFilter.isExpressSmsCandidate(sample))
            assertFalse("通知监听应排除金融/敏感通知: $sample", PickupMessageFilter.isExpressNotificationCandidate(sample))
        }
    }

    @Test
    fun oemAndDynamicDefaultSmsPackagesAreRecognized() {
        val oemSmsPackages = listOf(
            "com.android.mms",
            "com.google.android.apps.messaging",
            "com.miui.sms",
            "com.coloros.mms",
            "com.oplus.mms",
            "com.vivo.message",
            "com.huawei.mms",
            "com.hihonor.mms",
            "com.samsung.android.messaging",
        )
        for (pkg in oemSmsPackages) {
            assertEquals("短信", PickupMessageFilter.resolveNotificationSource(pkg, defaultSmsPackage = null))
        }

        // 运行时动态合并默认短信包名
        assertEquals("短信", PickupMessageFilter.resolveNotificationSource("com.meizu.mms", defaultSmsPackage = "com.meizu.mms"))
        assertNull(PickupMessageFilter.resolveNotificationSource("com.meizu.mms", defaultSmsPackage = "com.android.mms"))
        assertNull(PickupMessageFilter.resolveNotificationSource("com.unknown.chat", defaultSmsPackage = null))
        assertEquals("菜鸟驿站", PickupMessageFilter.resolveNotificationSource("com.cainiao.wireless", defaultSmsPackage = null))
    }
}
