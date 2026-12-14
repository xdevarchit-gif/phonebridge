@file:Suppress("DEPRECATION")

package com.phonebridge.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.hardware.Camera
import android.os.Bundle
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors
import kotlin.math.abs

/** Full-screen camera that reads the pairing QR code shown by the Mac app. */
class ScanActivity : Activity(), SurfaceHolder.Callback, Camera.PreviewCallback {

    private var camera: Camera? = null
    private var holder: SurfaceHolder? = null
    private var frameW = 0
    private var frameH = 0
    @Volatile private var busy = false
    @Volatile private var done = false
    private val pool = Executors.newSingleThreadExecutor()
    private val reader = MultiFormatReader().apply {
        setHints(mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE), DecodeHintType.TRY_HARDER to true))
    }
    private lateinit var hint: TextView

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        val surface = SurfaceView(this)
        surface.holder.addCallback(this)
        root.addView(surface, FrameLayout.LayoutParams(-1, -1))

        // Square guide in the middle of the screen.
        val side = (resources.displayMetrics.widthPixels * 0.7f).toInt()
        root.addView(View(this).apply {
            background = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(dp(3), Color.WHITE)
                cornerRadius = dp(24).toFloat()
            }
        }, FrameLayout.LayoutParams(side, side, Gravity.CENTER))

        hint = TextView(this).apply {
            text = "Point the camera at the QR code on your Mac"
            setTextColor(Color.WHITE); textSize = 16f; gravity = Gravity.CENTER
            setPadding(dp(24), dp(14), dp(24), dp(14))
            background = GradientDrawable().apply { setColor(Color.parseColor("#B3000000")); cornerRadius = dp(16).toFloat() }
        }
        root.addView(hint, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
            bottomMargin = dp(72); leftMargin = dp(20); rightMargin = dp(20)
        })
        setContentView(root)

        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 1)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) startCamera()
        else hint.text = "Camera permission is needed to scan the code. You can also type the code instead."
    }

    override fun surfaceCreated(h: SurfaceHolder) { holder = h; startCamera() }
    override fun surfaceChanged(h: SurfaceHolder, format: Int, width: Int, height: Int) {}
    override fun surfaceDestroyed(h: SurfaceHolder) { holder = null; stopCamera() }

    override fun onResume() { super.onResume(); startCamera() }
    override fun onPause() { stopCamera(); super.onPause() }

    private fun startCamera() {
        val h = holder ?: return
        if (camera != null || done) return
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) return
        try {
            val cam = Camera.open() ?: Camera.open(0)
            val p = cam.parameters
            val size = p.supportedPreviewSizes.minByOrNull { abs(it.width - 1280) + abs(it.height - 720) }
            if (size != null) p.setPreviewSize(size.width, size.height)
            val modes = p.supportedFocusModes ?: emptyList()
            when {
                Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE in modes -> p.focusMode = Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE
                Camera.Parameters.FOCUS_MODE_AUTO in modes -> p.focusMode = Camera.Parameters.FOCUS_MODE_AUTO
            }
            cam.parameters = p
            frameW = cam.parameters.previewSize.width
            frameH = cam.parameters.previewSize.height
            cam.setDisplayOrientation(90)
            cam.setPreviewDisplay(h)
            cam.setPreviewCallback(this)
            cam.startPreview()
            camera = cam
        } catch (e: Exception) {
            hint.text = "Could not open the camera. You can type the code instead."
        }
    }

    private fun stopCamera() {
        val cam = camera ?: return
        camera = null
        try { cam.setPreviewCallback(null); cam.stopPreview() } catch (_: Exception) {}
        try { cam.release() } catch (_: Exception) {}
    }

    override fun onPreviewFrame(data: ByteArray?, cam: Camera?) {
        if (data == null || busy || done || frameW == 0 || data.size < frameW * frameH) return
        busy = true
        val w = frameW
        val h = frameH
        pool.execute {
            try {
                val source = PlanarYUVLuminanceSource(data, w, h, 0, 0, w, h, false)
                val text = reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))).text
                if (text != null && text.startsWith("phonebridge://")) {
                    done = true
                    runOnUiThread {
                        setResult(RESULT_OK, Intent().putExtra("text", text))
                        finish()
                    }
                } else {
                    runOnUiThread { hint.text = "That is not a PhoneBridge code. Scan the one in the Mac app." }
                }
            } catch (_: Exception) {
                // No code in this frame.
            } finally {
                reader.reset()
                busy = false
            }
        }
    }

    override fun onDestroy() {
        pool.shutdownNow()
        super.onDestroy()
    }
}
