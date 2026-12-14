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
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.telephony.PhoneStateListener
import android.telephony.SmsManager
import android.telephony.SubscriptionInfo
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.util.Log
import org.json.JSONArray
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
        private const val TAG = "PhoneBridge"
        private const val SMS_SENT = "com.phonebridge.app.SMS_SENT"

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
    private var outgoing = false
    private var smsRequest = 0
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
        try { unregisterReceiver(smsSentReceiver) } catch (_: Exception) {}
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
            val port = p.getInt("port", DEFAULT_PORT)
            // Every address we know for the Mac: typed by hand, the last one that worked,
            // found on the Wi-Fi, and the ones from the QR code.
            val hosts = (listOf(p.getString("manual_host", ""), p.getString("last_host", ""), p.getString("host", "")) +
                (p.getString("qr_hosts", "") ?: "").split(","))
                .map { (it ?: "").trim() }.filter { it.isNotEmpty() }.distinct()
            if (code.isBlank()) { setStatus("Scan the QR code shown on your Mac", false); pause(5000); continue }
            if (hosts.isEmpty()) { setStatus("Looking for your Mac on this Wi-Fi…", false); pause(4000); continue }

            var welcomed = false
            var reached = false
            try {
                if (!connected) setStatus("Connecting to your Mac…", false)
                var s: Socket? = null
                var host = ""
                for (h in hosts) {
                    try {
                        val t = Socket()
                        t.connect(InetSocketAddress(h, port), 2500)
                        s = t
                        host = h
                        break
                    } catch (_: Exception) {
                    }
                }
                if (s == null) throw IOException("no host reachable")
                reached = true
                s.tcpNoDelay = true
                s.keepAlive = true
                s.soTimeout = 45000
                val k = Crypto.deriveKey(code)
                key = k
                socket = s
                out = DataOutputStream(BufferedOutputStream(s.getOutputStream()))
                val input = DataInputStream(BufferedInputStream(s.getInputStream()))
                send(
                    statusJson("hello")
                        .put("device", Build.MANUFACTURER.replaceFirstChar { it.uppercase() } + " " + Build.MODEL)
                        .put("btname", bluetoothName())
                )

                while (running) {
                    val len = input.readInt()
                    if (len <= 0 || len > 16_000_000) throw IOException("bad frame")
                    val buf = ByteArray(len)
                    input.readFully(buf)
                    val msg = JSONObject(String(Crypto.open(k, buf), Charsets.UTF_8))
                    if (!welcomed) {
                        welcomed = true
                        prefs().edit().putString("last_host", host).apply()
                        setStatus("Connected to " + msg.optString("name", "Mac"), true)
                        syncAll()
                    }
                    handle(msg)
                }
            } catch (e: Exception) {
                Log.i(TAG, "link closed: $e")
            } finally {
                closeSocket()
            }
            if (!running) break
            setStatus(
                when {
                    reached && !welcomed -> "Mac refused the connection — scan the QR code again"
                    reached -> "Reconnecting…"
                    else -> "Mac not reachable — same Wi-Fi? Is PhoneBridge open on the Mac?"
                }, false
            )
            pause(if (reached && welcomed) 1000 else 3000)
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
            .put("sims", JSONArray(subs().map { "SIM ${it.simSlotIndex + 1} · ${it.displayName ?: it.carrierName ?: ""}" }))
    }

    /** The name this phone shows in Bluetooth lists, so the Mac can find it among its paired devices. */
    private fun bluetoothName(): String = try {
        android.provider.Settings.Secure.getString(contentResolver, "bluetooth_name")
            ?: android.provider.Settings.Global.getString(contentResolver, android.provider.Settings.Global.DEVICE_NAME) ?: ""
    } catch (_: Exception) {
        ""
    }

    /** Active SIM cards, in slot order. Empty without the Phone permission. */
    private fun subs(): List<SubscriptionInfo> = try {
        getSystemService(SubscriptionManager::class.java).activeSubscriptionInfoList
            ?.sortedBy { it.simSlotIndex } ?: emptyList()
    } catch (_: Exception) {
        emptyList()
    }

    private fun syncAll() {
        workPool.execute {
            send(statusJson("status"))
            send(JSONObject().put("t", "contacts").put("items", PhoneData.contacts(this)))
            send(JSONObject().put("t", "sms_list").put("items", PhoneData.sms(this)))
            send(JSONObject().put("t", "call_log").put("items", PhoneData.callLog(this)))
            send(JSONObject().put("t", "call").put("state", lastCallState).put("outgoing", outgoing).put("number", lastNumber).put("name", PhoneData.nameFor(lastNumber)))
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
                    if (lastCallState == "idle") outgoing = true
                    lastCallState = "active"
                }
                else -> {
                    lastCallState = "idle"
                }
            }
            Log.i(TAG, "call state $lastCallState outgoing=$outgoing")
            send(
                JSONObject().put("t", "call").put("state", lastCallState).put("outgoing", outgoing)
                    .put("number", lastNumber).put("name", PhoneData.nameFor(lastNumber))
            )
            if (lastCallState == "idle") { lastNumber = ""; outgoing = false }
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
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(smsSentReceiver, IntentFilter(SMS_SENT), Context.RECEIVER_NOT_EXPORTED)
            else registerReceiver(smsSentReceiver, IntentFilter(SMS_SENT))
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
        val t = msg.optString("t")
        if (t != "ping") Log.i(TAG, "command from Mac: $t")
        when (t) {
            "ping" -> send(JSONObject().put("t", "pong"))
            "sync" -> syncAll()
            "dial" -> main.post { dial(msg.optString("number"), msg.optInt("sim", -1)) }
            "answer" -> main.post { callAction("answer") { it.acceptRingingCall() } }
            "hangup" -> main.post { callAction("end") { it.endCall() } }
            "send_sms" -> workPool.execute { sendSms(msg.optString("address"), msg.optString("body"), msg.optInt("sim", -1)) }
            "dismiss_notif" -> try { NotifListener.instance?.cancelNotification(msg.optString("key")) } catch (_: Exception) {}
            "find_phone" -> main.post { findPhone() }
        }
    }

    private fun fail(what: String, e: Exception?) {
        Log.w(TAG, what, e)
        val detail = e?.let { ": ${it.message ?: it.javaClass.simpleName}" } ?: ""
        send(JSONObject().put("t", "error").put("message", what + detail))
    }

    /**
     * Picks the SIM for a call. Without this a two-SIM phone shows a "choose SIM" box on its
     * own screen and the call never starts from the Mac.
     */
    private fun callAccount(tm: TelecomManager, sim: Int): PhoneAccountHandle? {
        try {
            val accounts = tm.callCapablePhoneAccounts
            val list = subs()
            if (sim in list.indices) {
                val subId = list[sim].subscriptionId
                val tel = getSystemService(TelephonyManager::class.java)
                val match = accounts.firstOrNull { h ->
                    try {
                        (Build.VERSION.SDK_INT >= 30 && tel.getSubscriptionId(h) == subId) || h.id == subId.toString()
                    } catch (_: Exception) {
                        false
                    }
                } ?: accounts.getOrNull(sim)
                if (match != null) return match
            }
            return tm.getDefaultOutgoingPhoneAccount("tel") ?: accounts.firstOrNull()
        } catch (e: Exception) {
            Log.w(TAG, "no phone account", e)
            return null
        }
    }

    private fun dial(number: String, sim: Int) {
        if (number.isBlank()) return
        val uri = Uri.fromParts("tel", number, null)
        try {
            val tm = getSystemService(TelecomManager::class.java)
            val extras = Bundle()
            callAccount(tm, sim)?.let { extras.putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, it) }
            lastNumber = number
            tm.placeCall(uri, extras)
            Log.i(TAG, "placeCall sent, sim=$sim account=${extras.containsKey(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE)}")
            send(JSONObject().put("t", "dial_ok").put("number", number))
            // Some phones ignore the request while the app is in the background: try the plain way too.
            main.postDelayed({
                if (lastCallState == "idle") {
                    Log.w(TAG, "call did not start, trying ACTION_CALL")
                    try {
                        startActivity(Intent(Intent.ACTION_CALL, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (e: Exception) {
                        Log.w(TAG, "ACTION_CALL failed", e)
                    }
                }
            }, 2500)
            main.postDelayed({
                if (lastCallState == "idle") fail("The phone did not start the call. Unlock it and open PhoneBridge once, then try again", null)
            }, 7000)
        } catch (e: Exception) {
            try {
                startActivity(Intent(Intent.ACTION_CALL, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                send(JSONObject().put("t", "dial_ok").put("number", number))
            } catch (e2: Exception) {
                fail("The phone could not start the call. Open PhoneBridge on the phone and allow the Phone permission", e)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun callAction(name: String, action: (TelecomManager) -> Any?) {
        try {
            val r = action(getSystemService(TelecomManager::class.java))
            Log.i(TAG, "call $name -> $r")
            if (r == false) fail("The phone would not $name the call", null)
        } catch (e: Exception) {
            fail("Could not $name the call. Open PhoneBridge on the phone and allow the Phone permission", e)
        }
    }

    private val smsSentReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val ok = resultCode == android.app.Activity.RESULT_OK
            Log.i(TAG, "sms sent result=$resultCode")
            send(JSONObject().put("t", "sms_sent").put("address", intent.getStringExtra("address") ?: "").put("ok", ok))
            if (ok) main.postDelayed(smsSync, 800)
            else fail("The text was not sent (code $resultCode). Check the SIM balance or signal", null)
        }
    }

    private fun sendSms(address: String, body: String, sim: Int) {
        if (address.isBlank() || body.isBlank()) return
        try {
            val list = subs()
            var subId = if (sim in list.indices) list[sim].subscriptionId else SubscriptionManager.getDefaultSmsSubscriptionId()
            if (subId == SubscriptionManager.INVALID_SUBSCRIPTION_ID) {
                subId = list.firstOrNull()?.subscriptionId ?: SubscriptionManager.INVALID_SUBSCRIPTION_ID
            }
            @Suppress("DEPRECATION")
            val sms = when {
                subId == SubscriptionManager.INVALID_SUBSCRIPTION_ID ->
                    if (Build.VERSION.SDK_INT >= 31) getSystemService(SmsManager::class.java) else SmsManager.getDefault()
                Build.VERSION.SDK_INT >= 31 -> getSystemService(SmsManager::class.java).createForSubscriptionId(subId)
                else -> SmsManager.getSmsManagerForSubscriptionId(subId)
            }
            val sent = PendingIntent.getBroadcast(
                this, ++smsRequest, Intent(SMS_SENT).setPackage(packageName).putExtra("address", address),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT
            )
            val parts = sms.divideMessage(body)
            if (parts.size > 1) {
                val intents = ArrayList<PendingIntent?>()
                intents.add(sent)
                repeat(parts.size - 1) { intents.add(null) }
                sms.sendMultipartTextMessage(address, null, parts, intents, null)
            } else {
                sms.sendTextMessage(address, null, body, sent, null)
            }
            Log.i(TAG, "sms handed to SIM sub=$subId parts=${parts.size}")
        } catch (e: Exception) {
            send(JSONObject().put("t", "sms_sent").put("address", address).put("ok", false))
            fail("Could not send the text. Open PhoneBridge on the phone and allow the SMS permission", e)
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
