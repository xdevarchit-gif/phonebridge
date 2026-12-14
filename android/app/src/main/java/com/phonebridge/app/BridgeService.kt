package com.phonebridge.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.database.ContentObserver
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.CallLog
import android.provider.ContactsContract
import android.provider.Telephony
import android.telecom.TelecomManager
import android.telephony.PhoneStateListener
import android.telephony.SmsManager
import android.telephony.TelephonyManager
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executors
import javax.crypto.SecretKey

/**
 * Always-on link to the Mac. Finds the Mac on the Wi-Fi (Bonjour), keeps an encrypted
 * connection open, pushes calls / SMS / notifications / status, and runs commands from the Mac.
 */
class BridgeService : Service() {

    companion object {
        const val DEFAULT_PORT = 47821
        private const val SERVICE_TYPE = "_phonebridge._tcp"

        @Volatile var instance: BridgeService? = null
        @Volatile var status: String = "Not running"
        @Volatile var connected: Boolean = false
        @Volatile var onStatus: (() -> Unit)? = null

        fun start(ctx: Context) {
            ctx.startForegroundService(Intent(ctx, BridgeService::class.java))
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val sendPool = Executors.newSingleThreadExecutor()
    private val workPool = Executors.newSingleThreadExecutor()
    private val waitLock = Object()

    @Volatile private var running = false
    @Volatile private var socket: Socket? = null
    @Volatile private var out: DataOutputStream? = null
    @Volatile private var key: SecretKey? = null

    private var watchersOn = false
    private var phoneListenerOn = false
    private var discovering = false
    private var lastNumber = ""
    private var lastCallState = "idle"
    private var lastBattery = -1
    private var lastCharging = false
    private var ringtone: Ringtone? = null

    private fun prefs() = getSharedPreferences("bridge", Context.MODE_PRIVATE)

    // ---------------------------------------------------------------- lifecycle

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel("link", "Mac connection", NotificationManager.IMPORTANCE_LOW)
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(1, buildNotification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        registerWatchers()
        startDiscovery()
        if (!running) {
            running = true
            Thread({ loop() }, "bridge-link").start()
        } else {
            // Settings may have changed (new code / new permissions): reconnect or resync.
            if (intent?.getBooleanExtra("reconnect", false) == true) closeSocket()
            else if (connected) syncAll()
            wake()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        closeSocket()
        wake()
        try { contentResolver.unregisterContentObserver(smsObserver) } catch (_: Exception) {}
        try { contentResolver.unregisterContentObserver(callObserver) } catch (_: Exception) {}
        try { contentResolver.unregisterContentObserver(contactObserver) } catch (_: Exception) {}
        try { unregisterReceiver(stateReceiver) } catch (_: Exception) {}
        try {
            @Suppress("DEPRECATION")
            getSystemService(TelephonyManager::class.java).listen(phoneListener, PhoneStateListener.LISTEN_NONE)
        } catch (_: Exception) {}
        try { if (discovering) getSystemService(NsdManager::class.java).stopServiceDiscovery(discoveryListener) } catch (_: Exception) {}
        instance = null
        setStatus("Not running", false)
        super.onDestroy()
    }

    private fun buildNotification(): Notification {
        val pi = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, "link")
            .setSmallIcon(R.drawable.ic_stat)
            .setContentTitle("PhoneBridge")
            .setContentText(status)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    private fun setStatus(text: String, isConnected: Boolean) {
        if (status == text && connected == isConnected) return
        status = text
        connected = isConnected
        if (instance != null) {
            try { getSystemService(NotificationManager::class.java).notify(1, buildNotification()) } catch (_: Exception) {}
        }
        onStatus?.invoke()
    }

    private fun wake() = synchronized(waitLock) { waitLock.notifyAll() }
    private fun pause(ms: Long) = synchronized(waitLock) { try { waitLock.wait(ms) } catch (_: InterruptedException) {} }

    // ---------------------------------------------------------------- connection

    private fun loop() {
        while (running) {
            val p = prefs()
            val code = p.getString("code", "") ?: ""
            val host = (p.getString("manual_host", "") ?: "").ifBlank { p.getString("host", "") ?: "" }
            val port = p.getInt("port", DEFAULT_PORT)
            if (code.isBlank()) { setStatus("Enter the pairing code from your Mac", false); pause(5000); continue }
            if (host.isBlank()) { setStatus("Looking for your Mac on this Wi-Fi…", false); pause(4000); continue }

            var welcomed = false
            var reached = false
            try {
                if (!connected) setStatus("Connecting to $host…", false)
                val s = Socket()
                s.connect(InetSocketAddress(host, port), 5000)
                reached = true
                s.tcpNoDelay = true
                s.keepAlive = true
                s.soTimeout = 45000
                val k = Crypto.deriveKey(code)
                key = k
                socket = s
                out = DataOutputStream(BufferedOutputStream(s.getOutputStream()))
                val input = DataInputStream(BufferedInputStream(s.getInputStream()))
                send(statusJson("hello").put("device", Build.MANUFACTURER.replaceFirstChar { it.uppercase() } + " " + Build.MODEL))

                while (running) {
                    val len = input.readInt()
                    if (len <= 0 || len > 16_000_000) throw IOException("bad frame")
                    val buf = ByteArray(len)
                    input.readFully(buf)
                    val msg = JSONObject(String(Crypto.open(k, buf), Charsets.UTF_8))
                    if (!welcomed) {
                        welcomed = true
                        setStatus("Connected to " + msg.optString("name", "Mac"), true)
                        syncAll()
                    }
                    handle(msg)
                }
            } catch (_: Exception) {
            } finally {
                closeSocket()
            }
            if (!running) break
            setStatus(
                when {
                    reached && !welcomed -> "Mac refused the connection — check the pairing code"
                    reached -> "Reconnecting…"
                    else -> "Mac not reachable — same Wi-Fi? Is PhoneBridge open on the Mac?"
                }, false
            )
            pause(3000)
        }
    }

    private fun closeSocket() {
        out = null
        try { socket?.close() } catch (_: Exception) {}
        socket = null
    }

    fun send(json: JSONObject) {
        sendPool.execute {
            val o = out ?: return@execute
            val k = key ?: return@execute
            try {
                val data = Crypto.seal(k, json.toString().toByteArray(Charsets.UTF_8))
                synchronized(o) {
                    o.writeInt(data.size)
                    o.write(data)
                    o.flush()
                }
            } catch (_: Exception) {
                closeSocket()
            }
        }
    }

    // ---------------------------------------------------------------- discovery

    private val discoveryListener = object : NsdManager.DiscoveryListener {
        override fun onDiscoveryStarted(serviceType: String) {}
        override fun onDiscoveryStopped(serviceType: String) { discovering = false }
        override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) { discovering = false }
        override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
        override fun onServiceLost(serviceInfo: NsdServiceInfo) {}
        override fun onServiceFound(serviceInfo: NsdServiceInfo) {
            try {
                @Suppress("DEPRECATION")
                getSystemService(NsdManager::class.java).resolveService(serviceInfo, object : NsdManager.ResolveListener {
                    override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}
                    override fun onServiceResolved(info: NsdServiceInfo) {
                        @Suppress("DEPRECATION")
                        val addr = info.host?.hostAddress ?: return
                        prefs().edit().putString("host", addr).putInt("port", info.port).apply()
                        if (!connected) wake()
                    }
                })
            } catch (_: Exception) {
            }
        }
    }

    private fun startDiscovery() {
        if (discovering) return
        try {
            getSystemService(NsdManager::class.java)
                .discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, discoveryListener)
            discovering = true
        } catch (_: Exception) {
        }
    }

    // ---------------------------------------------------------------- phone -> Mac

    private fun statusJson(type: String): JSONObject {
        val bm = getSystemService(BatteryManager::class.java)
        val am = getSystemService(AudioManager::class.java)
        val ringer = when (am.ringerMode) {
            AudioManager.RINGER_MODE_SILENT -> "silent"
            AudioManager.RINGER_MODE_VIBRATE -> "vibrate"
            else -> "normal"
        }
        return JSONObject().put("t", type)
            .put("battery", bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
            .put("charging", bm.isCharging)
            .put("ringer", ringer)
    }

    private fun syncAll() {
        workPool.execute {
            send(statusJson("status"))
            send(JSONObject().put("t", "contacts").put("items", PhoneData.contacts(this)))
            send(JSONObject().put("t", "sms_list").put("items", PhoneData.sms(this)))
            send(JSONObject().put("t", "call_log").put("items", PhoneData.callLog(this)))
            send(JSONObject().put("t", "call").put("state", lastCallState).put("number", lastNumber).put("name", PhoneData.nameFor(lastNumber)))
        }
    }

    private val smsSync = Runnable {
        workPool.execute { send(JSONObject().put("t", "sms_list").put("items", PhoneData.sms(this))) }
    }
    private val callSync = Runnable {
        workPool.execute { send(JSONObject().put("t", "call_log").put("items", PhoneData.callLog(this))) }
    }
    private val contactSync = Runnable {
        workPool.execute { send(JSONObject().put("t", "contacts").put("items", PhoneData.contacts(this))) }
    }

    private fun debounce(r: Runnable, ms: Long) {
        main.removeCallbacks(r)
        if (connected) main.postDelayed(r, ms)
    }

    private val smsObserver = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) = debounce(smsSync, 500)
    }
    private val callObserver = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) = debounce(callSync, 1500)
    }
    private val contactObserver = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) = debounce(contactSync, 5000)
    }

    private val stateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_BATTERY_CHANGED) {
                val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                val charging = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0
                if (level == lastBattery && charging == lastCharging) return
                lastBattery = level
                lastCharging = charging
            }
            if (connected) send(statusJson("status"))
        }
    }

    @Suppress("DEPRECATION")
    private val phoneListener = object : PhoneStateListener() {
        @Deprecated("Deprecated in Java")
        override fun onCallStateChanged(state: Int, phoneNumber: String?) {
            when (state) {
                TelephonyManager.CALL_STATE_RINGING -> {
                    if (!phoneNumber.isNullOrBlank()) lastNumber = phoneNumber
                    lastCallState = "ringing"
                }
                TelephonyManager.CALL_STATE_OFFHOOK -> {
                    if (!phoneNumber.isNullOrBlank()) lastNumber = phoneNumber
                    lastCallState = "active"
                }
                else -> {
                    lastCallState = "idle"
                }
            }
            send(
                JSONObject().put("t", "call").put("state", lastCallState)
                    .put("number", lastNumber).put("name", PhoneData.nameFor(lastNumber))
            )
            if (lastCallState == "idle") lastNumber = ""
        }
    }

    /** Safe to call repeatedly; registers whatever the currently granted permissions allow. */
    private fun registerWatchers() {
        if (!watchersOn) {
            watchersOn = true
            try { contentResolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, smsObserver) } catch (_: Exception) {}
            try { contentResolver.registerContentObserver(CallLog.Calls.CONTENT_URI, true, callObserver) } catch (_: Exception) {}
            try { contentResolver.registerContentObserver(ContactsContract.Contacts.CONTENT_URI, true, contactObserver) } catch (_: Exception) {}
            val f = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
            f.addAction(AudioManager.RINGER_MODE_CHANGED_ACTION)
            registerReceiver(stateReceiver, f)
        }
        if (!phoneListenerOn) {
            try {
                @Suppress("DEPRECATION")
                getSystemService(TelephonyManager::class.java).listen(phoneListener, PhoneStateListener.LISTEN_CALL_STATE)
                phoneListenerOn = true
            } catch (_: Exception) {
                // READ_PHONE_STATE not granted yet; retried on the next start.
            }
        }
    }

    // ---------------------------------------------------------------- Mac -> phone

    private fun handle(msg: JSONObject) {
        when (msg.optString("t")) {
            "ping" -> send(JSONObject().put("t", "pong"))
            "sync" -> syncAll()
            "dial" -> main.post { dial(msg.optString("number")) }
            "answer" -> main.post { callAction { it.acceptRingingCall() } }
            "hangup" -> main.post { callAction { it.endCall() } }
            "send_sms" -> workPool.execute { sendSms(msg.optString("address"), msg.optString("body")) }
            "dismiss_notif" -> try { NotifListener.instance?.cancelNotification(msg.optString("key")) } catch (_: Exception) {}
            "find_phone" -> main.post { findPhone() }
        }
    }

    private fun fail(what: String, e: Exception) {
        send(JSONObject().put("t", "error").put("message", "$what: ${e.message ?: e.javaClass.simpleName}"))
    }

    private fun dial(number: String) {
        if (number.isBlank()) return
        try {
            lastNumber = number
            getSystemService(TelecomManager::class.java).placeCall(Uri.fromParts("tel", number, null), Bundle())
        } catch (e: Exception) {
            fail("Could not place the call (allow the Phone permission on the phone)", e)
        }
    }

    @Suppress("DEPRECATION")
    private fun callAction(action: (TelecomManager) -> Unit) {
        try {
            action(getSystemService(TelecomManager::class.java))
        } catch (e: Exception) {
            fail("Could not control the call (allow the Phone permission on the phone)", e)
        }
    }

    private fun sendSms(address: String, body: String) {
        if (address.isBlank() || body.isBlank()) return
        try {
            @Suppress("DEPRECATION")
            val sms = if (Build.VERSION.SDK_INT >= 31) getSystemService(SmsManager::class.java) else SmsManager.getDefault()
            val parts = sms.divideMessage(body)
            if (parts.size > 1) sms.sendMultipartTextMessage(address, null, parts, null, null)
            else sms.sendTextMessage(address, null, body, null, null)
            send(JSONObject().put("t", "sms_sent").put("address", address).put("ok", true))
            main.postDelayed(smsSync, 1500)
        } catch (e: Exception) {
            send(JSONObject().put("t", "sms_sent").put("address", address).put("ok", false))
            fail("Could not send the text (allow the SMS permission on the phone)", e)
        }
    }

    private fun findPhone() {
        try {
            ringtone?.stop()
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            val r = RingtoneManager.getRingtone(this, uri) ?: return
            r.audioAttributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            r.play()
            ringtone = r
            main.postDelayed({ try { r.stop() } catch (_: Exception) {} }, 10000)
        } catch (_: Exception) {
        }
    }
}
