package com.spendpause.spendpause_mobile

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.spendpause.app/ai_logic"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var aiAdapter: SpendPauseAiAdapter

    private var pendingSharedText: String? = null
    private var pendingSharedImagePath: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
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
        if (!::aiAdapter.isInitialized) {
            aiAdapter = SpendPauseAiAdapter(applicationContext)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDiagnostics" -> {
                        scope.launch {
                            try {
                                result.success(aiAdapter.getDiagnostics())
                            } catch (e: Throwable) {
                                result.error("DIAGNOSTICS_ERROR", e.message, null)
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
    }
}
