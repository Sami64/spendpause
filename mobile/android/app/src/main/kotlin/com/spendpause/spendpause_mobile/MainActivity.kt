package com.spendpause.spendpause_mobile

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.spendpause.app/ai_logic"
    private val notifChannelName = "com.spendpause.app/notifications"
    private val notifPermissionReqCode = 4091
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var aiAdapter: SpendPauseAiAdapter
    private var systemSplashExited = Build.VERSION.SDK_INT < Build.VERSION_CODES.S
    private var splashReply: MethodChannel.Result? = null

    private var pendingSharedText: String? = null
    private var pendingSharedImagePath: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener {
                it.remove()
                systemSplashExited = true
                splashReply?.success(null)
                splashReply = null
            }
        }
        aiAdapter = SpendPauseAiAdapter(applicationContext)
        handleIncomingShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIncomingShareIntent(intent)
    }

    private fun handleIncomingShareIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND) return
        val mime = intent.type ?: return
        if (mime.startsWith("text/")) {
            pendingSharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
        } else if (mime.startsWith("image/")) {
            @Suppress("DEPRECATION")
            val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            if (uri != null) {
                pendingSharedImagePath = copyUriToCache(uri)
            }
        }
    }

    private fun copyUriToCache(uri: Uri): String? {
        return try {
            val outFile = File(cacheDir, "shared_receipt_${System.currentTimeMillis()}.jpg")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
            outFile.absolutePath
        } catch (_: Throwable) {
            null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.spendpause.app/launch")
            .setMethodCallHandler { call, result ->
                if (call.method != "waitForSystemSplash") {
                    result.notImplemented()
                } else if (systemSplashExited) {
                    result.success(null)
                } else {
                    splashReply = result
                }
            }
        if (!::aiAdapter.isInitialized) {
            aiAdapter = SpendPauseAiAdapter(applicationContext)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAndroidAppCheckDebugToken" -> {
                        result.success(
                            BuildConfig.ANDROID_APP_CHECK_DEBUG_TOKEN.takeIf {
                                BuildConfig.DEBUG && it.isNotEmpty()
                            }
                        )
                    }

                    "getDiagnostics" -> {
                        scope.launch {
                            try {
                                result.success(aiAdapter.getDiagnostics())
                            } catch (e: Throwable) {
                                result.error("DIAGNOSTICS_ERROR", e.message, null)
                            }
                        }
                    }

                    "downloadLocalModel" -> {
                        scope.launch {
                            try {
                                aiAdapter.downloadLocalModel()
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("MODEL_DOWNLOAD_ERROR", e.message, null)
                            }
                        }
                    }

                    "interpretPrivateReceiptLocalOnly" -> {
                        val rawText = call.argument<String>("rawText")
                        val imagePath = call.argument<String>("imagePath")
                        val fallbackCurrency = call.argument<String>("fallbackCurrency") ?: "GHS"
                        scope.launch {
                            try {
                                val data = aiAdapter.interpretPrivateReceiptLocalOnly(
                                    rawText = rawText,
                                    imagePath = imagePath,
                                    fallbackCurrency = fallbackCurrency,
                                )
                                result.success(data)
                            } catch (e: Throwable) {
                                result.error("LOCAL_RECEIPT_ERROR", e.message, null)
                            }
                        }
                    }

                    "askPurchaseCoachLocalOnly" -> {
                        val prompt = call.argument<String>("prompt")
                        if (prompt.isNullOrBlank()) {
                            result.error("INVALID_COACH_PROMPT", "A question is required.", null)
                        } else {
                            scope.launch {
                                try {
                                    result.success(aiAdapter.askPurchaseCoachLocalOnly(prompt))
                                } catch (error: CancellationException) {
                                    throw error
                                } catch (error: Exception) {
                                    result.error("LOCAL_COACH_ERROR", "The local model could not answer.", null)
                                }
                            }
                        }
                    }

                    "checkPurchaseHybrid" -> {
                        val merchantName = call.argument<String>("merchantName") ?: "Store"
                        val productTitle = call.argument<String>("productTitle") ?: "Purchase"
                        val currency = call.argument<String>("currency") ?: "GHS"
                        val visibleSummaryText = call.argument<String>("visibleSummaryText") ?: ""
                        val imagePath = call.argument<String>("imagePath")
                        val allowCloudFallback = call.argument<Boolean>("allowCloudFallback") ?: false
                        scope.launch {
                            try {
                                val data = aiAdapter.checkPurchaseHybrid(
                                    merchantName = merchantName,
                                    productTitle = productTitle,
                                    currency = currency,
                                    visibleSummaryText = visibleSummaryText,
                                    imagePath = imagePath,
                                    allowCloudFallback = allowCloudFallback,
                                    cloudModelName = call.argument<String>("cloudModelName")
                                        ?: SpendPauseAiAdapter.CLOUD_FALLBACK_MODEL,
                                )
                                result.success(data)
                            } catch (e: Throwable) {
                                result.error("PURCHASE_CHECK_ERROR", e.message, null)
                            }
                        }
                    }

                    "findCheaperOptionsGrounded" -> {
                        val productTitle = call.argument<String>("productTitle") ?: ""
                        val currency = call.argument<String>("currency") ?: "GHS"
                        val currentAmountMinor = call.argument<Int>("currentAmountMinor") ?: 0
                        scope.launch {
                            try {
                                val data = aiAdapter.findCheaperOptionsGrounded(
                                    productTitle = productTitle,
                                    currency = currency,
                                    currentAmountMinor = currentAmountMinor,
                                )
                                result.success(data)
                            } catch (e: Throwable) {
                                result.error("GROUNDING_ERROR", e.message, null)
                            }
                        }
                    }

                    "consumePendingSharedContent" -> {
                        val payload = mapOf(
                            "text" to pendingSharedText,
                            "imagePath" to pendingSharedImagePath,
                        )
                        pendingSharedText = null
                        pendingSharedImagePath = null
                        result.success(payload)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, notifChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                            SpendPauseNotificationReceiver.ensureChannel(applicationContext)
                            result.success(true)
                        } else if (ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS,
                            ) == PackageManager.PERMISSION_GRANTED
                        ) {
                            SpendPauseNotificationReceiver.ensureChannel(applicationContext)
                            result.success(true)
                        } else {
                            pendingPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                notifPermissionReqCode,
                            )
                        }
                    }

                    "showNotification" -> {
                        val id = call.argument<String>("id") ?: "spendpause"
                        val title = call.argument<String>("title") ?: "SpendPause"
                        val body = call.argument<String>("body") ?: ""
                        SpendPauseNotificationReceiver.postNow(applicationContext, id, title, body)
                        result.success(null)
                    }

                    "scheduleNotification" -> {
                        val id = call.argument<String>("id") ?: "spendpause"
                        val title = call.argument<String>("title") ?: "SpendPause"
                        val body = call.argument<String>("body") ?: ""
                        val triggerAt = call.argument<Number>("triggerAtMillis")?.toLong()
                            ?: (System.currentTimeMillis() + 60_000L)
                        val intent = Intent(this, SpendPauseNotificationReceiver::class.java).apply {
                            putExtra("id", id)
                            putExtra("title", title)
                            putExtra("body", body)
                        }
                        val pending = PendingIntent.getBroadcast(
                            this,
                            id.hashCode(),
                            intent,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                        )
                        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                        alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pending)
                        result.success(null)
                    }

                    "cancelNotification" -> {
                        val id = call.argument<String>("id")
                        if (!id.isNullOrBlank()) {
                            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            manager.cancel(id.hashCode())
                            val intent = Intent(this, SpendPauseNotificationReceiver::class.java)
                            val pending = PendingIntent.getBroadcast(
                                this,
                                id.hashCode(),
                                intent,
                                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
                            )
                            if (pending != null) {
                                val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                                alarmManager.cancel(pending)
                            }
                        }
                        result.success(null)
                    }

                    "cancelAllNotifications" -> {
                        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        manager.cancelAll()
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == notifPermissionReqCode) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted) {
                SpendPauseNotificationReceiver.ensureChannel(applicationContext)
            }
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }
}
