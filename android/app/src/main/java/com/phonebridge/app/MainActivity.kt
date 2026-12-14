package com.phonebridge.app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

class MainActivity : Activity() {

    private val bg = Color.parseColor("#0F0B1E")
    private val card = Color.parseColor("#1B1533")
    private val field = Color.parseColor("#120D26")
    private val accent = Color.parseColor("#7C5CFF")
    private val soft = Color.parseColor("#2A2148")
    private val green = Color.parseColor("#3DDC84")
    private val amber = Color.parseColor("#FFB454")
    private val textDim = Color.parseColor("#9AA4B2")

    private lateinit var statusDot: View
    private lateinit var statusText: TextView
    private lateinit var codeEdit: EditText
    private lateinit var hostEdit: EditText
    private lateinit var permList: LinearLayout

    private fun prefs() = getSharedPreferences("bridge", Context.MODE_PRIVATE)
    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private val runtimePerms: Array<String>
        get() {
            val list = mutableListOf(
                Manifest.permission.READ_PHONE_STATE, Manifest.permission.READ_CALL_LOG,
                Manifest.permission.CALL_PHONE, Manifest.permission.ANSWER_PHONE_CALLS,
                Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS,
                Manifest.permission.READ_CONTACTS
            )
            if (Build.VERSION.SDK_INT >= 33) list.add(Manifest.permission.POST_NOTIFICATIONS)
            return list.toTypedArray()
        }

    private fun granted(vararg p: String) = p.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    private fun round(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color); cornerRadius = dp(radius).toFloat()
    }

    private fun label(text: String, size: Float, color: Int = Color.WHITE, bold: Boolean = false) = TextView(this).apply {
        this.text = text; textSize = size; setTextColor(color)
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    private fun cardLayout() = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = round(card, 20)
        setPadding(dp(18), dp(18), dp(18), dp(18))
        layoutParams = LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(14) }
    }

    private fun input(hint: String) = EditText(this).apply {
        this.hint = hint
        setHintTextColor(textDim); setTextColor(Color.WHITE); textSize = 17f
        background = round(field, 12)
        setPadding(dp(14), dp(13), dp(14), dp(13))
        isSingleLine = true
        layoutParams = LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(10) }
    }

    private fun button(text: String, color: Int, onClick: () -> Unit) = Button(this).apply {
        this.text = text; isAllCaps = false; textSize = 16f
        setTextColor(Color.WHITE); background = round(color, 14); stateListAnimator = null
        layoutParams = LinearLayout.LayoutParams(-1, dp(50)).apply { topMargin = dp(12) }
        setOnClickListener { onClick() }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(28), dp(20), dp(32))
        }

        root.addView(label("PhoneBridge", 30f, bold = true))
        root.addView(label("Calls, texts and notifications on your Mac", 15f, textDim))

        // Status
        val statusCard = cardLayout()
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        statusDot = View(this).apply { layoutParams = LinearLayout.LayoutParams(dp(12), dp(12)).apply { rightMargin = dp(12) } }
        statusText = label("", 16f)
        row.addView(statusDot); row.addView(statusText)
        statusCard.addView(row)
        root.addView(statusCard)

        // Pairing
        val pair = cardLayout()
        pair.addView(label("Pair with your Mac", 18f, bold = true))
        pair.addView(label("Open PhoneBridge on the Mac and scan the QR code it shows. That is all.", 14f, textDim))
        pair.addView(button("Scan QR code", accent) { startActivityForResult(Intent(this, ScanActivity::class.java), 7) })
        pair.addView(label("Or type the code by hand", 13f, textDim).apply { setPadding(0, dp(16), 0, 0) })
        codeEdit = input("XXXX-XXXX-XXXX").apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            typeface = Typeface.MONOSPACE
            setText(prefs().getString("code", ""))
        }
        hostEdit = input("Mac IP address (optional)").apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            setText(prefs().getString("manual_host", ""))
        }
        pair.addView(codeEdit)
        pair.addView(hostEdit)
        pair.addView(label("Leave the IP empty: the Mac is found automatically on the same Wi-Fi.", 13f, textDim).apply {
            setPadding(0, dp(8), 0, 0)
        })
        pair.addView(button("Connect", soft) { connect() })
        root.addView(pair)

        // Permissions
        val perms = cardLayout()
        perms.addView(label("Permissions", 18f, bold = true))
        permList = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(0, dp(6), 0, 0) }
        perms.addView(permList)
        perms.addView(button("Allow calls, SMS and contacts", accent) { requestPermissions(runtimePerms, 1) })
        perms.addView(button("Allow notification access", soft) {
            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
        })
        perms.addView(button("Keep running in background", soft) {
            try {
                startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            } catch (_: Exception) {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            }
        })
        perms.addView(label(
            "If Android says a setting is restricted: Settings → Apps → PhoneBridge → ⋮ → Allow restricted settings.",
            13f, textDim
        ).apply { setPadding(0, dp(12), 0, 0) })
        root.addView(perms)

        setContentView(ScrollView(this).apply {
            setBackgroundColor(bg)
            fitsSystemWindows = true
            addView(root, ViewGroup.LayoutParams(-1, -2))
        })
        applyPairing(intent?.dataString)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 7 && resultCode == RESULT_OK) applyPairing(data?.getStringExtra("text"))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        applyPairing(intent.dataString)
    }

    /** Reads phonebridge://pair?c=CODE&h=ip,ip&p=port from the Mac's QR code and connects. */
    private fun applyPairing(text: String?) {
        if (text.isNullOrBlank()) return
        val uri = try { Uri.parse(text) } catch (_: Exception) { null }
        val code = Crypto.normalize(uri?.getQueryParameter("c") ?: "")
        if (uri?.scheme != "phonebridge" || code.isEmpty()) {
            Toast.makeText(this, "That is not a PhoneBridge code", Toast.LENGTH_LONG).show()
            return
        }
        prefs().edit()
            .putString("code", code)
            .putString("qr_hosts", uri.getQueryParameter("h") ?: "")
            .putInt("port", uri.getQueryParameter("p")?.toIntOrNull() ?: BridgeService.DEFAULT_PORT)
            .putString("manual_host", "")
            .remove("last_host")
            .apply()
        codeEdit.setText(code)
        hostEdit.setText("")
        Toast.makeText(this, "Code scanned. Connecting…", Toast.LENGTH_SHORT).show()
        startForegroundService(Intent(this, BridgeService::class.java).putExtra("reconnect", true))
        refresh()
    }

    private fun connect() {
        prefs().edit()
            .putString("code", Crypto.normalize(codeEdit.text.toString()))
            .putString("manual_host", hostEdit.text.toString().trim())
            .apply()
        if (Crypto.normalize(codeEdit.text.toString()).isEmpty()) { refresh(); return }
        startForegroundService(Intent(this, BridgeService::class.java).putExtra("reconnect", true))
        refresh()
    }

    override fun onResume() {
        super.onResume()
        BridgeService.onStatus = { runOnUiThread { refresh() } }
        if (!prefs().getString("code", "").isNullOrBlank()) {
            try { BridgeService.start(this) } catch (_: Exception) {}
        }
        refresh()
    }

    override fun onPause() {
        BridgeService.onStatus = null
        super.onPause()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (!prefs().getString("code", "").isNullOrBlank()) {
            try { BridgeService.start(this) } catch (_: Exception) {}
        }
        refresh()
    }

    private fun refresh() {
        statusText.text = if (prefs().getString("code", "").isNullOrBlank()) "Not paired yet" else BridgeService.status
        statusDot.background = round(if (BridgeService.connected) green else amber, 6)

        val notifAccess = (Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: "")
            .contains(packageName)
        val battery = getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)
        val items = listOf(
            "See and answer calls" to granted(Manifest.permission.READ_PHONE_STATE, Manifest.permission.READ_CALL_LOG, Manifest.permission.ANSWER_PHONE_CALLS),
            "Dial from the Mac" to granted(Manifest.permission.CALL_PHONE),
            "Read and send texts" to granted(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS),
            "Contact names" to granted(Manifest.permission.READ_CONTACTS),
            "App notifications on the Mac" to notifAccess,
            "Stay connected in background" to battery
        )
        permList.removeAllViews()
        for ((name, ok) in items) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
                setPadding(0, dp(8), 0, dp(8))
            }
            row.addView(label(name, 15f).apply { layoutParams = LinearLayout.LayoutParams(0, -2, 1f) })
            row.addView(label(if (ok) "Allowed" else "Needed", 14f, if (ok) green else amber, bold = true))
            permList.addView(row)
        }
    }
}
