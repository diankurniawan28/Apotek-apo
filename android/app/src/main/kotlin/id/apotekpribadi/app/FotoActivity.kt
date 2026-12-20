@file:Suppress("DEPRECATION")
package id.apotekpribadi.app

import android.app.Activity
import android.hardware.Camera
import android.os.Bundle
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout

class FotoActivity : Activity(), SurfaceHolder.Callback {
    companion object { var jpeg: ByteArray? = null }
    private var camera: Camera? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val frame = FrameLayout(this)
        val preview = SurfaceView(this)
        preview.holder.addCallback(this)
        frame.addView(preview)
        val shutter = Button(this).apply {
            text = "Ambil foto"
            setOnClickListener {
                val active = camera ?: return@setOnClickListener
                isEnabled = false
                try {
                    active.takePicture(null, null, Camera.PictureCallback { bytes, _ ->
                        if (!isFinishing && !isDestroyed) {
                            jpeg = bytes
                            setResult(RESULT_OK)
                            finish()
                        }
                    })
                } catch (_: Exception) { finish() }
            }
        }
        frame.addView(shutter, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM).apply {
            bottomMargin = (48 * resources.displayMetrics.density).toInt()
        })
        setContentView(frame)
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        try {
            val info = Camera.CameraInfo()
            Camera.getCameraInfo(0, info)
            val active = Camera.open(0)
            camera = active
            val angle = (info.orientation - windowManager.defaultDisplay.rotation * 90 + 360) % 360
            active.setDisplayOrientation(angle)
            active.parameters = active.parameters.apply {
                setRotation(angle)
                supportedPictureSizes.filter { it.width <= 2560 }.maxByOrNull { it.width }?.let {
                    setPictureSize(it.width, it.height)
                }
                if (supportedFocusModes.contains(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE)) {
                    focusMode = Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE
                }
            }
            active.setPreviewDisplay(holder)
            active.startPreview()
        } catch (_: Exception) { finish() }
    }
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, w: Int, h: Int) {}
    override fun surfaceDestroyed(holder: SurfaceHolder) {
        camera?.release()
        camera = null
    }
}
