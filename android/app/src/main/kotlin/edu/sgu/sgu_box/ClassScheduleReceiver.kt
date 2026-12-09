package edu.sgu.sgu_box

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * 接收课程边界闹钟与开机广播，触发自动静音/恢复及锁屏下节课通知刷新。
 */
class ClassScheduleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action
        if (action == ClassAutomationManager.ACTION_TICK ||
            action == Intent.ACTION_BOOT_COMPLETED
        ) {
            ClassAutomationManager.syncAndApply(context.applicationContext)
        }
    }
}
