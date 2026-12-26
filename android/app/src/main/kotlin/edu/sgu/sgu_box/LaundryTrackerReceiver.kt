package edu.sgu.sgu_box

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class LaundryTrackerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val pending = goAsync()
        val taskId = intent.getStringExtra(LaundryTrackerManager.EXTRA_TASK_ID)
        val input = if (taskId != null) mapOf("id" to taskId) else emptyMap<String, Any>()
        LaundryTrackerManager.submit(context, action, input) {
            pending.finish()
        }
    }
}
