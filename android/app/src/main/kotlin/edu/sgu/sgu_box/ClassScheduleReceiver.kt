package edu.sgu.sgu_box

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class ClassScheduleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val appContext = context.applicationContext
        val pending = goAsync()
        ClassAutomationManager.submit(appContext, action, mapOf("start" to intent.getLongExtra("start", 0))) {
            TodayTimetableWidgetProvider.requestUpdate(appContext)
            pending.finish()
        }
    }
}
