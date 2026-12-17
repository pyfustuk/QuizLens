package com.quizlens.quizlens

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import java.io.File
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "com.quizlens.quizlens/native"
        private const val EVENT_CHANNEL = "com.quizlens.quizlens/events"
        private const val REQ_OVERLAY = 5101
        private const val REQ_PROJECTION = 5102
        private const val REQ_NOTIF = 5103
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var pendingStartResult: MethodChannel.Result? = null
    private var pendingStyleConfig: Map<String, Any?> = emptyMap()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        QuizOverlayService.onCaptureAvailable = { jpeg, w, h ->
            mainHandler.post {
                eventSink?.success(
                    mapOf(
                        "type" to "capture",
                        "bytes" to jpeg,
                        "width" to w,
                        "height" to h
                    )
                )
            }
        }
        QuizOverlayService.onOverlayStatusChanged = { running ->
            mainHandler.post {
                eventSink?.success(
                    mapOf(
                        "type" to "status",
                        "running" to running
                    )
                )
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> {
                        result.success(
                            mapOf(
                                "overlayPermission" to Settings.canDrawOverlays(this),
                                "running" to (QuizOverlayService.instance != null)
                            )
                        )
                    }

                    "requestOverlayPermission" -> {
                        if (Settings.canDrawOverlays(this)) {
                            result.success(true)
                        } else {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName")
                            )
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_OVERLAY)
                            result.success(false)
                        }
                    }

                    "startOverlay" -> {
                        if (!Settings.canDrawOverlays(this)) {
                            result.error("NO_OVERLAY_PERMISSION", "Overlay permission required", null)
                            return@setMethodCallHandler
                        }
                        requestNotificationIfNeeded()
                        @Suppress("UNCHECKED_CAST")
                        pendingStyleConfig = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                        if (QuizOverlayService.instance != null) {
                            QuizOverlayService.instance?.updateStyleConfig(pendingStyleConfig)
                            result.success(true)
                            return@setMethodCallHandler
                        }
                        pendingStartResult = result
                        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        @Suppress("DEPRECATION")
                        startActivityForResult(mgr.createScreenCaptureIntent(), REQ_PROJECTION)
                    }

                    "stopOverlay" -> {
                        val intent = Intent(this, QuizOverlayService::class.java).apply {
                            action = QuizOverlayService.ACTION_STOP
                        }
                        startService(intent)
                        result.success(true)
                    }

                    "updateStyle" -> {
                        @Suppress("UNCHECKED_CAST")
                        val cfg = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                        pendingStyleConfig = cfg
                        QuizOverlayService.instance?.updateStyleConfig(cfg)
                        result.success(true)
                    }

                    "showAnswer" -> {
                        val shortAnswer = call.argument<String>("shortAnswer") ?: ""
                        val explanation = call.argument<String>("explanation") ?: ""
                        @Suppress("UNCHECKED_CAST")
                        val rawTargets = (call.argument<List<Map<String, Any?>>>("targets")) ?: emptyList()
                        val targets = rawTargets.map { m ->
                            mapOf(
                                "x" to ((m["x"] as? Number)?.toDouble() ?: 500.0),
                                "y" to ((m["y"] as? Number)?.toDouble() ?: 500.0),
                                "xmin" to ((m["xmin"] as? Number)?.toDouble() ?: 320.0),
                                "ymin" to ((m["ymin"] as? Number)?.toDouble() ?: 465.0),
                                "xmax" to ((m["xmax"] as? Number)?.toDouble() ?: 680.0),
                                "ymax" to ((m["ymax"] as? Number)?.toDouble() ?: 535.0)
                            )
                        }
                        QuizOverlayService.instance?.showAnswerOverlay(shortAnswer, explanation, targets)
                        result.success(true)
                    }

                    "setBusy" -> {
                        val busy = call.argument<Boolean>("busy") ?: false
                        QuizOverlayService.instance?.setBusyState(busy)
                        result.success(true)
                    }

                    "clearAnswer" -> {
                        QuizOverlayService.instance?.clearAnswerOverlay()
                        result.success(true)
                    }

                    "getAppInfo" -> {
                        val ver = try {
                            packageManager.getPackageInfo(packageName, 0).versionName ?: "1.1.0"
                        } catch (_: Throwable) {
                            "1.1.0"
                        }
                        result.success(
                            mapOf(
                                "version" to ver,
                                "cacheDir" to cacheDir.absolutePath
                            )
                        )
                    }

                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        val apkFile = File(path)
                        if (!apkFile.exists()) {
                            result.success("file_missing")
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            val permIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(permIntent)
                            result.success("need_permission")
                            return@setMethodCallHandler
                        }
                        try {
                            val uri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                apkFile
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_ACTIVITY_NEW_TASK
                                )
                            }
                            startActivity(installIntent)
                            result.success("started")
                        } catch (e: Throwable) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PROJECTION) {
            val res = pendingStartResult
            pendingStartResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val svcIntent = Intent(this, QuizOverlayService::class.java).apply {
                    action = QuizOverlayService.ACTION_START
                    putExtra(QuizOverlayService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(QuizOverlayService.EXTRA_RESULT_DATA, data)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(svcIntent)
                } else {
                    startService(svcIntent)
                }
                mainHandler.postDelayed({
                    QuizOverlayService.instance?.updateStyleConfig(pendingStyleConfig)
                }, 300L)
                res?.success(true)
            } else {
                res?.error("CAPTURE_DENIED", "Screen capture permission denied", null)
            }
        }
    }

    private fun requestNotificationIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val ok = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!ok) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQ_NOTIF
                )
            }
        }
    }
}
