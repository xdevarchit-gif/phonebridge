package com.phonebridge.app

import android.app.Notification
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.telecom.TelecomManager
import org.json.JSONObject

/** Mirrors app notifications (WhatsApp, etc.) to the Mac. SMS and calls are sent separately, so those apps are skipped. */
class NotifListener : NotificationListenerService() {
    companion object {
        @Volatile var instance: NotifListener? = null
    }

    override fun onListenerConnected() { instance = this }
    override fun onListenerDisconnected() { instance = null }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val svc = BridgeService.instance ?: return
        if (sbn.packageName == packageName || sbn.isOngoing) return
        val n = sbn.notification ?: return
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        try {
            if (sbn.packageName == Telephony.Sms.getDefaultSmsPackage(this)) return
            if (sbn.packageName == getSystemService(TelecomManager::class.java)?.defaultDialerPackage) return
        } catch (_: Exception) {
        }
        val title = n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = (n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: n.extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: ""
        if (title.isBlank() && text.isBlank()) return
        val app = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
        } catch (_: Exception) {
            sbn.packageName
        }
        svc.send(
            JSONObject().put("t", "notif").put("key", sbn.key).put("app", app)
                .put("title", title).put("text", text).put("time", sbn.postTime)
        )
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        BridgeService.instance?.send(JSONObject().put("t", "notif_removed").put("key", sbn.key))
    }
}
