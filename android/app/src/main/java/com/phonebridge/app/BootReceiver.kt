package com.phonebridge.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val code = context.getSharedPreferences("bridge", Context.MODE_PRIVATE).getString("code", "") ?: ""
        if (code.isNotBlank()) {
            try { BridgeService.start(context) } catch (_: Exception) {}
        }
    }
}
