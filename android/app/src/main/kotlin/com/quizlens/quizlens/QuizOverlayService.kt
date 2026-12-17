package com.quizlens.quizlens

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.DisplayMetrics
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat
import java.io.ByteArrayOutputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class QuizOverlayService : Service() {
    companion object {
        const val ACTION_START = "com.quizlens.quizlens.START_OVERLAY"
        const val ACTION_STOP = "com.quizlens.quizlens.STOP_OVERLAY"
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        private const val CHANNEL_ID = "quizlens_overlay_channel"
        private const val NOTIF_ID = 5201

        @Volatile
        var instance: QuizOverlayService? = null

        var onCaptureAvailable: ((ByteArray, Int, Int) -> Unit)? = null
        var onOverlayStatusChanged: ((Boolean) -> Unit)? = null
    }

    private lateinit var windowManager: WindowManager
    private val mainHandler = Handler(Looper.getMainLooper())

    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null

    private var screenW = 1080
    private var screenH = 2400
    private var captureW = 720
    private var captureH = 1600
    private var density = 3f

    private var triggerView: FrameLayout? = null
    private var triggerParams: WindowManager.LayoutParams? = null
    private var triggerLabel: TextView? = null
    private var isBusy = false

    private var answerOverlayView: View? = null
    private var clearAnswerRunnable: Runnable? = null

    // Live customizable button settings
    private var btnSizeDp = 50
    private var btnThicknessDp = 8
    private var btnCornerRadiusDp = 14
    private var btnBorderWidthDp = 2
    private var btnIconSizeSp = 16
    private var btnOpacity = 0.88f
    private var btnColor = Color.parseColor("#E5A93C")
    private var btnShape = "circle" // circle | rounded | pill | microDot | barVertical | barHorizontal | diamond | ring | ghost
    private var btnIconText = "●"
    private var btnDoubleTap = false
    private var btnSnapEdge = true
    private var hideBtnOnAnswer = false

    // Live customizable answer display settings
    private var answerDisplayMode = "dot" // dot | highlight | dotAndBadge | badge | card
    private var answerDotStyle = "ringed" // ringed | solid | hollowRing | crosshair | underline
    private var answerColor = Color.parseColor("#4BBF8B")
    private var answerDotSizeDp = 16
    private var answerStrokeWidthDp = 2
    private var answerFillOpacity = 0.22f
    private var answerFontSizeSp = 14
    private var answerOffsetYDp = 44
    private var answerOpacity = 0.92f
    private var answerCorner = "top_right" // top_left | top_right | bottom_left | bottom_right
    private var answerAutoHideMs = 6000L

    private var lastTapTimeMs = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        density = resources.displayMetrics.density
        readScreenMetrics()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }

        ensureNotificationChannel()
        val notif = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIF_ID,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            )
        } else {
            startForeground(NOTIF_ID, notif)
        }

        val resultCode = intent?.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
            ?: Activity.RESULT_CANCELED
        @Suppress("DEPRECATION")
        val resultData = intent?.getParcelableExtra<Intent>(EXTRA_RESULT_DATA)

        if (resultCode == Activity.RESULT_OK && resultData != null) {
            setupMediaProjection(resultCode, resultData)
        }

        showFloatingButton()
        onOverlayStatusChanged?.invoke(true)
        return START_STICKY
    }

    override fun onDestroy() {
        clearAnswerOverlay()
        removeFloatingButton()
        releaseProjection()
        instance = null
        onOverlayStatusChanged?.invoke(false)
        super.onDestroy()
    }

    private fun readScreenMetrics() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = windowManager.currentWindowMetrics.bounds
            screenW = max(1, bounds.width())
            screenH = max(1, bounds.height())
        } else {
            val dm = DisplayMetrics()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealMetrics(dm)
            screenW = max(1, dm.widthPixels)
            screenH = max(1, dm.heightPixels)
        }
        val scale = min(1.0f, 720f / screenW.toFloat())
        captureW = max(360, (screenW * scale).roundToInt())
        captureH = max(640, (screenH * scale).roundToInt())
    }

    private fun setupMediaProjection(resultCode: Int, data: Intent) {
        releaseProjection()
        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val mp = mgr.getMediaProjection(resultCode, data) ?: return
        mediaProjection = mp

        mp.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                mainHandler.post { stopSelf() }
            }
        }, mainHandler)

        val reader = ImageReader.newInstance(captureW, captureH, PixelFormat.RGBA_8888, 2)
        imageReader = reader
        virtualDisplay = mp.createVirtualDisplay(
            "QuizLensCapture",
            captureW,
            captureH,
            resources.displayMetrics.densityDpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            reader.surface,
            null,
            mainHandler
        )
    }

    private fun releaseProjection() {
        try { virtualDisplay?.release() } catch (_: Throwable) {}
        try { imageReader?.close() } catch (_: Throwable) {}
        try { mediaProjection?.stop() } catch (_: Throwable) {}
        virtualDisplay = null
        imageReader = null
        mediaProjection = null
    }

    fun updateStyleConfig(cfg: Map<String, Any?>) {
        mainHandler.post {
            (cfg["btnSizeDp"] as? Number)?.let { btnSizeDp = it.toInt().coerceIn(16, 96) }
            (cfg["btnThicknessDp"] as? Number)?.let { btnThicknessDp = it.toInt().coerceIn(4, 28) }
            (cfg["btnCornerRadiusDp"] as? Number)?.let { btnCornerRadiusDp = it.toInt().coerceIn(0, 48) }
            (cfg["btnBorderWidthDp"] as? Number)?.let { btnBorderWidthDp = it.toInt().coerceIn(0, 6) }
            (cfg["btnIconSizeSp"] as? Number)?.let { btnIconSizeSp = it.toInt().coerceIn(8, 30) }
            (cfg["btnOpacity"] as? Number)?.let { btnOpacity = it.toFloat().coerceIn(0.05f, 1.0f) }
            (cfg["btnColor"] as? Number)?.let { btnColor = it.toInt() }
            (cfg["btnShape"] as? String)?.let { btnShape = it }
            (cfg["btnIconText"] as? String)?.let { btnIconText = it }
            (cfg["btnDoubleTap"] as? Boolean)?.let { btnDoubleTap = it }
            (cfg["btnSnapEdge"] as? Boolean)?.let { btnSnapEdge = it }
            (cfg["hideBtnOnAnswer"] as? Boolean)?.let { hideBtnOnAnswer = it }

            (cfg["answerDisplayMode"] as? String)?.let { answerDisplayMode = it }
            (cfg["answerDotStyle"] as? String)?.let { answerDotStyle = it }
            (cfg["answerColor"] as? Number)?.let { answerColor = it.toInt() }
            (cfg["answerDotSizeDp"] as? Number)?.let { answerDotSizeDp = it.toInt().coerceIn(4, 48) }
            (cfg["answerStrokeWidthDp"] as? Number)?.let { answerStrokeWidthDp = it.toInt().coerceIn(1, 8) }
            (cfg["answerFillOpacity"] as? Number)?.let { answerFillOpacity = it.toFloat().coerceIn(0.0f, 0.65f) }
            (cfg["answerFontSizeSp"] as? Number)?.let { answerFontSizeSp = it.toInt().coerceIn(10, 24) }
            (cfg["answerOffsetYDp"] as? Number)?.let { answerOffsetYDp = it.toInt().coerceIn(0, 180) }
            (cfg["answerOpacity"] as? Number)?.let { answerOpacity = it.toFloat().coerceIn(0.15f, 1.0f) }
            (cfg["answerCorner"] as? String)?.let { answerCorner = it }
            val ms = (cfg["answerAutoHideMs"] as? Number)?.toLong()
            if (ms != null) {
                answerAutoHideMs = ms.coerceIn(0L, 300000L)
            } else {
                (cfg["answerAutoHideSec"] as? Number)?.let {
                    answerAutoHideMs = (it.toLong().coerceIn(0L, 300L)) * 1000L
                }
            }

            applyButtonAppearance()
        }
    }

    fun setBusyState(busy: Boolean) {
        mainHandler.post {
            isBusy = busy
            applyButtonAppearance()
        }
    }

    private fun overlayWindowType(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
    }

    private fun showFloatingButton() {
        if (triggerView != null) {
            applyButtonAppearance()
            return
        }

        val container = FrameLayout(this)
        val label = TextView(this).apply {
            gravity = Gravity.CENTER
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.parseColor("#0E0E10"))
        }
        container.addView(
            label,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
        triggerView = container
        triggerLabel = label

        val sizePx = dp(btnSizeDp)
        val params = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = screenW - sizePx - dp(14)
            y = (screenH * 0.42f).roundToInt()
        }
        triggerParams = params

        var startX = 0
        var startY = 0
        var touchX = 0f
        var touchY = 0f
        var moved = false
        var downAt = 0L

        container.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    startX = params.x
                    startY = params.y
                    touchX = event.rawX
                    touchY = event.rawY
                    moved = false
                    downAt = System.currentTimeMillis()
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - touchX).roundToInt()
                    val dy = (event.rawY - touchY).roundToInt()
                    if (abs(dx) > dp(6) || abs(dy) > dp(6)) {
                        moved = true
                    }
                    if (moved) {
                        params.x = (startX + dx).coerceIn(0, screenW - params.width)
                        params.y = (startY + dy).coerceIn(dp(24), screenH - params.height - dp(24))
                        try {
                            windowManager.updateViewLayout(container, params)
                        } catch (_: Throwable) {}
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    val heldMs = System.currentTimeMillis() - downAt
                    if (moved) {
                        if (btnSnapEdge) {
                            val mid = params.x + params.width / 2
                            params.x = if (mid < screenW / 2) dp(8) else screenW - params.width - dp(8)
                            try {
                                windowManager.updateViewLayout(container, params)
                            } catch (_: Throwable) {}
                        }
                    } else if (heldMs >= 550L) {
                        clearAnswerOverlay()
                    } else {
                        val now = System.currentTimeMillis()
                        if (!btnDoubleTap || (now - lastTapTimeMs) < 420L) {
                            lastTapTimeMs = 0L
                            triggerScreenCapture()
                        } else {
                            lastTapTimeMs = now
                        }
                    }
                    true
                }
                else -> false
            }
        }

        try {
            windowManager.addView(container, params)
            applyButtonAppearance()
        } catch (_: Throwable) {
            triggerView = null
            triggerParams = null
        }
    }

    private fun applyButtonAppearance() {
        val view = triggerView ?: return
        val params = triggerParams ?: return
        val label = triggerLabel ?: return

        val baseSize = if (btnShape == "microDot") min(btnSizeDp, 32) else btnSizeDp
        val wPx: Int
        val hPx: Int
        when (btnShape) {
            "pill" -> {
                wPx = dp((baseSize * 1.55f).roundToInt())
                hPx = dp((baseSize * 0.78f).roundToInt().coerceAtLeast(24))
            }
            "barVertical" -> {
                wPx = dp(btnThicknessDp.coerceIn(4, 28))
                hPx = dp((baseSize * 1.35f).roundToInt().coerceIn(32, 140))
            }
            "barHorizontal" -> {
                wPx = dp((baseSize * 1.35f).roundToInt().coerceIn(32, 140))
                hPx = dp(btnThicknessDp.coerceIn(4, 28))
            }
            else -> {
                wPx = dp(baseSize)
                hPx = dp(baseSize)
            }
        }
        params.width = wPx
        params.height = hPx

        val radius = when (btnShape) {
            "rounded", "ghost" -> dp(btnCornerRadiusDp).toFloat()
            "barVertical", "barHorizontal" -> dp(btnCornerRadiusDp.coerceAtMost(min(btnThicknessDp, 24))).toFloat()
            "diamond" -> dp(min(btnCornerRadiusDp, 10)).toFloat()
            "pill" -> (hPx / 2f)
            else -> (min(wPx, hPx) / 2f)
        }

        val bg = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = radius
            when {
                isBusy -> {
                    setColor(Color.parseColor("#2A2A32"))
                    setStroke(dp(max(1, btnBorderWidthDp)), btnColor)
                }
                btnShape == "ring" -> {
                    setColor(Color.TRANSPARENT)
                    setStroke(dp(btnThicknessDp.coerceIn(2, 10)), btnColor)
                }
                btnShape == "ghost" -> {
                    setColor(Color.argb(26, Color.red(btnColor), Color.green(btnColor), Color.blue(btnColor)))
                    if (btnBorderWidthDp > 0) {
                        setStroke(dp(btnBorderWidthDp), Color.argb(90, Color.red(btnColor), Color.green(btnColor), Color.blue(btnColor)))
                    }
                }
                else -> {
                    setColor(btnColor)
                    if (btnBorderWidthDp > 0) {
                        setStroke(dp(btnBorderWidthDp), Color.argb(145, 255, 255, 255))
                    }
                }
            }
        }
        view.background = bg
        view.rotation = if (btnShape == "diamond") 45f else 0f
        label.rotation = if (btnShape == "diamond") -45f else 0f
        view.alpha = if (isBusy) 0.95f else btnOpacity

        val hideText = btnShape == "microDot" || btnShape == "barVertical" || btnShape == "barHorizontal" || btnShape == "ghost"
        val text = if (isBusy) "…" else if (hideText) "" else btnIconText
        label.text = text
        label.textSize = btnIconSizeSp.toFloat()
        label.setTextColor(
            when {
                isBusy -> btnColor
                btnShape == "ring" -> btnColor
                else -> contrastTextColor(btnColor)
            }
        )

        try {
            windowManager.updateViewLayout(view, params)
        } catch (_: Throwable) {}
    }

    private fun contrastTextColor(bgColor: Int): Int {
        val lum = (0.299 * Color.red(bgColor) + 0.587 * Color.green(bgColor) + 0.114 * Color.blue(bgColor)) / 255.0
        return if (lum > 0.55) Color.parseColor("#0E0E10") else Color.parseColor("#F5F4F0")
    }

    private fun removeFloatingButton() {
        triggerView?.let {
            try { windowManager.removeView(it) } catch (_: Throwable) {}
        }
        triggerView = null
        triggerParams = null
        triggerLabel = null
    }

    fun triggerScreenCapture() {
        if (isBusy) return
        val reader = imageReader ?: return
        clearAnswerOverlay()
        isBusy = true
        triggerView?.visibility = View.INVISIBLE

        mainHandler.postDelayed({
            try {
                val image = reader.acquireLatestImage()
                triggerView?.visibility = View.VISIBLE
                applyButtonAppearance()

                if (image == null) {
                    isBusy = false
                    applyButtonAppearance()
                    return@postDelayed
                }

                val jpegBytes = try {
                    val plane = image.planes[0]
                    val buffer = plane.buffer
                    val pixelStride = plane.pixelStride
                    val rowStride = plane.rowStride
                    val rowPadding = rowStride - pixelStride * captureW
                    val rawBmp = Bitmap.createBitmap(
                        captureW + rowPadding / pixelStride,
                        captureH,
                        Bitmap.Config.ARGB_8888
                    )
                    rawBmp.copyPixelsFromBuffer(buffer)
                    val cropped = Bitmap.createBitmap(rawBmp, 0, 0, captureW, captureH)
                    rawBmp.recycle()

                    val out = ByteArrayOutputStream()
                    cropped.compress(Bitmap.CompressFormat.JPEG, 74, out)
                    cropped.recycle()
                    out.toByteArray()
                } finally {
                    image.close()
                }

                onCaptureAvailable?.invoke(jpegBytes, screenW, screenH)
            } catch (_: Throwable) {
                triggerView?.visibility = View.VISIBLE
                isBusy = false
                applyButtonAppearance()
            }
        }, 70L)
    }

    fun showAnswerOverlay(
        shortAnswer: String,
        explanation: String,
        targets: List<Map<String, Double>>
    ) {
        mainHandler.post {
            isBusy = false
            applyButtonAppearance()
            clearAnswerOverlay()

            if (hideBtnOnAnswer) {
                triggerView?.visibility = View.INVISIBLE
            }

            val mode = answerDisplayMode
            if (mode == "card") {
                showCardOverlay(shortAnswer, explanation)
            } else {
                showCanvasAndBadgeOverlay(mode, shortAnswer, targets)
            }

            if (answerAutoHideMs > 0L) {
                val r = Runnable { clearAnswerOverlay() }
                clearAnswerRunnable = r
                mainHandler.postDelayed(r, answerAutoHideMs)
            }
        }
    }

    private fun showCanvasAndBadgeOverlay(
        mode: String,
        shortAnswer: String,
        targets: List<Map<String, Double>>
    ) {
        val root = FrameLayout(this)

        if (targets.isNotEmpty() && (mode == "dot" || mode == "highlight" || mode == "dotAndBadge")) {
            val canvasView = AnswerMarkerView(
                context = this,
                mode = mode,
                dotStyle = answerDotStyle,
                markerColor = answerColor,
                dotSizePx = dp(answerDotSizeDp).toFloat(),
                strokePx = dp(answerStrokeWidthDp).toFloat(),
                fillOpacity = answerFillOpacity,
                alphaFactor = answerOpacity,
                targets = targets
            )
            root.addView(
                canvasView,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT
                )
            )
        }

        if (shortAnswer.isNotBlank() && (mode == "badge" || mode == "dotAndBadge" || targets.isEmpty())) {
            val pill = TextView(this).apply {
                text = shortAnswer
                textSize = answerFontSizeSp.toFloat()
                typeface = Typeface.DEFAULT_BOLD
                setTextColor(Color.parseColor("#F5F4F0"))
                setPadding(dp(12), dp(7), dp(12), dp(7))
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(12).toFloat()
                    setColor(Color.argb((answerOpacity * 235).roundToInt(), 20, 20, 24))
                    setStroke(dp(max(1, answerStrokeWidthDp / 2)), answerColor)
                }
            }
            val lp = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                gravity = when (answerCorner) {
                    "top_left" -> Gravity.TOP or Gravity.START
                    "bottom_left" -> Gravity.BOTTOM or Gravity.START
                    "bottom_right" -> Gravity.BOTTOM or Gravity.END
                    else -> Gravity.TOP or Gravity.END
                }
                setMargins(dp(14), dp(answerOffsetYDp), dp(14), dp(answerOffsetYDp))
            }
            root.addView(pill, lp)
        }

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        )
        try {
            windowManager.addView(root, params)
            answerOverlayView = root
        } catch (_: Throwable) {}
    }

    private fun showCardOverlay(shortAnswer: String, explanation: String) {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(14))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(16).toFloat()
                setColor(Color.argb((answerOpacity * 245).roundToInt(), 23, 23, 27))
                setStroke(dp(1), answerColor)
            }
            setOnClickListener { clearAnswerOverlay() }
        }

        val title = TextView(this).apply {
            text = shortAnswer.ifBlank { "Відповідь" }
            textSize = (answerFontSizeSp + 1.5f)
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(answerColor)
        }
        card.addView(title)

        if (explanation.isNotBlank()) {
            val body = TextView(this).apply {
                text = explanation
                textSize = (answerFontSizeSp - 1f).coerceAtLeast(10f)
                setTextColor(Color.parseColor("#E6E5E0"))
                setPadding(0, dp(6), 0, 0)
            }
            card.addView(body)
        }

        val hint = TextView(this).apply {
            text = "Натисніть, щоб приховати"
            textSize = 10.5f
            setTextColor(Color.parseColor("#8F8E96"))
            setPadding(0, dp(8), 0, 0)
        }
        card.addView(hint)

        val params = WindowManager.LayoutParams(
            (screenW * 0.86f).roundToInt(),
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayWindowType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = when (answerCorner) {
                "bottom_left", "bottom_right" -> Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                else -> Gravity.TOP or Gravity.CENTER_HORIZONTAL
            }
            y = dp(answerOffsetYDp)
        }

        try {
            windowManager.addView(card, params)
            answerOverlayView = card
        } catch (_: Throwable) {}
    }

    fun clearAnswerOverlay() {
        clearAnswerRunnable?.let { mainHandler.removeCallbacks(it) }
        clearAnswerRunnable = null
        answerOverlayView?.let {
            try { windowManager.removeView(it) } catch (_: Throwable) {}
        }
        answerOverlayView = null
        if (!isBusy && triggerView != null) {
            triggerView?.visibility = View.VISIBLE
        }
    }

    private fun dp(value: Int): Int = (value * density).roundToInt()

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java)
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                val ch = NotificationChannel(
                    CHANNEL_ID,
                    "QuizLens Overlay",
                    NotificationManager.IMPORTANCE_LOW
                )
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("QuizLens активний")
            .setContentText("Плаваючий ШІ-асистент готовий до сканування")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    private class AnswerMarkerView(
        context: Context,
        private val mode: String,
        private val dotStyle: String,
        markerColor: Int,
        private val dotSizePx: Float,
        private val strokePx: Float,
        fillOpacity: Float,
        alphaFactor: Float,
        private val targets: List<Map<String, Double>>
    ) : View(context) {
        private val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = Color.argb(
                (alphaFactor * 245).roundToInt(),
                Color.red(markerColor),
                Color.green(markerColor),
                Color.blue(markerColor)
            )
        }
        private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(strokePx, dotSizePx * 0.14f)
            color = Color.argb(
                (alphaFactor * 200).roundToInt(),
                Color.red(markerColor),
                Color.green(markerColor),
                Color.blue(markerColor)
            )
        }
        private val highlightFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = Color.argb(
                (alphaFactor * fillOpacity * 255f).roundToInt().coerceIn(0, 220),
                Color.red(markerColor),
                Color.green(markerColor),
                Color.blue(markerColor)
            )
        }
        private val highlightStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(2f, strokePx)
            color = Color.argb(
                (alphaFactor * 230).roundToInt(),
                Color.red(markerColor),
                Color.green(markerColor),
                Color.blue(markerColor)
            )
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0f || h <= 0f) return

            for (t in targets) {
                val nx = ((t["x"] ?: 500.0) / 1000.0).toFloat().coerceIn(0.02f, 0.98f)
                val ny = ((t["y"] ?: 500.0) / 1000.0).toFloat().coerceIn(0.02f, 0.98f)
                val cx = nx * w
                val cy = ny * h
                val xmin = ((t["xmin"] ?: (nx * 1000.0 - 180.0)) / 1000.0).toFloat().coerceIn(0.01f, 0.99f) * w
                val ymin = ((t["ymin"] ?: (ny * 1000.0 - 35.0)) / 1000.0).toFloat().coerceIn(0.01f, 0.99f) * h
                val xmax = ((t["xmax"] ?: (nx * 1000.0 + 180.0)) / 1000.0).toFloat().coerceIn(0.01f, 0.99f) * w
                val ymax = ((t["ymax"] ?: (ny * 1000.0 + 35.0)) / 1000.0).toFloat().coerceIn(0.01f, 0.99f) * h

                if (mode == "highlight") {
                    val rect = RectF(
                        min(xmin, xmax),
                        min(ymin, ymax),
                        max(xmin, xmax),
                        max(ymin, ymax)
                    )
                    canvas.drawRoundRect(rect, 18f, 18f, highlightFillPaint)
                    canvas.drawRoundRect(rect, 18f, 18f, highlightStrokePaint)
                } else {
                    val r = dotSizePx / 2f
                    when (dotStyle) {
                        "solid" -> {
                            canvas.drawCircle(cx, cy, r, dotPaint)
                        }
                        "hollowRing" -> {
                            canvas.drawCircle(cx, cy, r * 1.25f, ringPaint)
                        }
                        "crosshair" -> {
                            val arm = r * 1.6f
                            canvas.drawLine(cx - arm, cy, cx + arm, cy, ringPaint)
                            canvas.drawLine(cx, cy - arm, cx, cy + arm, ringPaint)
                            canvas.drawCircle(cx, cy, r * 0.45f, dotPaint)
                        }
                        "underline" -> {
                            val yLine = max(ymin, ymax)
                            canvas.drawLine(min(xmin, xmax), yLine, max(xmin, xmax), yLine, highlightStrokePaint)
                        }
                        else -> {
                            canvas.drawCircle(cx, cy, r * 1.65f, ringPaint)
                            canvas.drawCircle(cx, cy, r, dotPaint)
                        }
                    }
                }
            }
        }
    }
}
