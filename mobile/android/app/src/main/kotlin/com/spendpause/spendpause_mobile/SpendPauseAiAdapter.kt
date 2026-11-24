package com.spendpause.spendpause_mobile

import android.content.Context
import android.graphics.BitmapFactory
import com.google.firebase.Firebase
import com.google.firebase.ai.InferenceMode
import com.google.firebase.ai.InferenceSource
import com.google.firebase.ai.OnDeviceConfig
import com.google.firebase.ai.OnDeviceModelOption
import com.google.firebase.ai.ai
import com.google.firebase.ai.ondevice.FirebaseAIOnDevice
import com.google.firebase.ai.type.GenerativeBackend
import com.google.firebase.ai.type.PublicPreviewAPI
import com.google.firebase.ai.type.Tool
import com.google.firebase.ai.type.content
import com.google.firebase.appcheck.appCheck
import com.google.firebase.appcheck.debug.DebugAppCheckProviderFactory
import com.google.firebase.appcheck.playintegrity.PlayIntegrityAppCheckProviderFactory
import com.google.firebase.initialize
import org.json.JSONObject
import java.io.File

/**
 * Native Kotlin Firebase AI Logic hybrid adapter for Android.
 *
 * - Private receipts/SMS/MoMo/images use InferenceMode.ONLY_ON_DEVICE with
 *   OnDeviceModelOption.PREVIEW (Gemini Nano 4 via AICore).
 * - Sanitized purchase checks use InferenceMode.PREFER_ON_DEVICE (or ONLY_ON_DEVICE
 *   when cloud fallback is opted out) with cloud fallback model gemini-3.5-flash-lite.
 * - Always reports the actual SDK response.inferenceSource (ON_DEVICE vs IN_CLOUD).
 * - Online alternatives use a separate cloud request with Tool.googleSearch().
 */
@OptIn(PublicPreviewAPI::class)
class SpendPauseAiAdapter(private val context: Context) {

    companion object {
        const val CLOUD_FALLBACK_MODEL = "gemini-3.5-flash-lite"
    }

    private var appCheckInstalled = false

    fun ensureInitialized() {
        if (appCheckInstalled) return
        Firebase.initialize(context)
        val factory = if (BuildConfig.DEBUG) {
            DebugAppCheckProviderFactory.getInstance()
        } else {
            PlayIntegrityAppCheckProviderFactory.getInstance()
        }
        Firebase.appCheck.installAppCheckProviderFactory(factory)
        appCheckInstalled = true
    }

    suspend fun getDiagnostics(): Map<String, Any?> {
        ensureInitialized()
        val statusString = try {
            val status = FirebaseAIOnDevice.checkStatus()
            status.toString()
        } catch (e: Throwable) {
            "UNAVAILABLE (${e.message})"
        }
        val available = statusString.contains("AVAILABLE", ignoreCase = true) &&
            !statusString.contains("UNAVAILABLE", ignoreCase = true)
        return mapOf(
            "platform" to "android",
            "localModelAvailable" to available,
            "localModelDescription" to "AICore Gemini Nano 4 (PREVIEW): $statusString",
            "appCheckReady" to appCheckInstalled,
        )
    }

    suspend fun interpretPrivateReceiptLocalOnly(
        rawText: String?,
        imagePath: String?,
        fallbackCurrency: String,
    ): Map<String, Any?> {
        ensureInitialized()

        val model = Firebase.ai(backend = GenerativeBackend.googleAI()).generativeModel(
            modelName = CLOUD_FALLBACK_MODEL,
            onDeviceConfig = OnDeviceConfig(
                mode = InferenceMode.ONLY_ON_DEVICE,
                modelOption = OnDeviceModelOption.PREVIEW,
            ),
        )

        val promptText = buildString {
            appendLine("Extract private receipt fields on-device.")
            appendLine("Return ONLY JSON: {\"merchant\": string, \"itemSummary\": string, \"amountMinor\": integer, \"currency\": \"GHS\", \"suggestedCategory\": \"Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other\", \"confidence\": 0.0..1.0}")
            appendLine("Convert major currency values to integer minor units (GH₵80.00 -> 8000). Default currency: $fallbackCurrency.")
            if (!rawText.isNullOrBlank()) {
                appendLine("Receipt text:")
                appendLine(rawText.take(1200))
            }
        }

        val bitmap = imagePath?.let { path ->
            val file = File(path)
            if (file.exists()) BitmapFactory.decodeFile(file.absolutePath) else null
        }

        val response = if (bitmap != null) {
            model.generateContent(
                content {
                    image(bitmap)
                    text(promptText)
                }
            )
        } else {
            model.generateContent(promptText)
        }

        val verifiedLocal = response.inferenceSource == InferenceSource.ON_DEVICE
        val parsed = extractJson(response.text.orEmpty())

        return mapOf(
            "merchant" to (parsed?.optString("merchant")?.takeIf { it.isNotBlank() } ?: "Receipt"),
            "itemSummary" to (parsed?.optString("itemSummary") ?: ""),
            "amountMinor" to (parsed?.optInt("amountMinor", 0) ?: 0),
            "currency" to (parsed?.optString("currency")?.takeIf { it.length == 3 } ?: fallbackCurrency),
            "suggestedCategory" to (parsed?.optString("suggestedCategory")?.takeIf { it.isNotBlank() } ?: "Other"),
            "confidence" to (parsed?.optDouble("confidence", 0.85) ?: 0.85),
            "inferenceSource" to if (verifiedLocal) "ON_DEVICE" else "MANUAL",
            "modelName" to if (verifiedLocal) "gemini-nano-4-preview" else null,
        )
    }

    suspend fun checkPurchaseHybrid(
        merchantName: String,
        productTitle: String,
        currency: String,
        visibleSummaryText: String,
        imagePath: String?,
        allowCloudFallback: Boolean,
    ): Map<String, Any?> {
        ensureInitialized()

        // Private shelf/screenshot images are ALWAYS processed local-only.
        val hasImage = !imagePath.isNullOrBlank() && File(imagePath).exists()
        val mode = if (allowCloudFallback && !hasImage) {
            InferenceMode.PREFER_ON_DEVICE
        } else {
            InferenceMode.ONLY_ON_DEVICE
        }

        val model = Firebase.ai(backend = GenerativeBackend.googleAI()).generativeModel(
            modelName = CLOUD_FALLBACK_MODEL,
            onDeviceConfig = OnDeviceConfig(
                mode = mode,
                modelOption = OnDeviceModelOption.PREVIEW,
            ),
        )

        val promptText = buildString {
            appendLine("Extract purchase check fields as JSON only:")
            appendLine("{\"productTitle\": string, \"merchantName\": string, \"amountMinor\": integer or null, \"currency\": string, \"suggestedCategory\": \"Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other\", \"confidence\": 0.0..1.0}")
            appendLine("Merchant: $merchantName")
            appendLine("Product: $productTitle")
            appendLine("Currency hint: $currency")
            appendLine("Visible summary:\n$visibleSummaryText")
        }

        val response = if (hasImage) {
            val bitmap = BitmapFactory.decodeFile(imagePath)
            model.generateContent(
                content {
                    if (bitmap != null) image(bitmap)
                    text(promptText)
                }
            )
        } else {
            model.generateContent(promptText)
        }

        val sourceWire = when (response.inferenceSource) {
            InferenceSource.ON_DEVICE -> "ON_DEVICE"
            InferenceSource.IN_CLOUD -> "IN_CLOUD"
            else -> "MANUAL"
        }
        val modelUsed = when (response.inferenceSource) {
            InferenceSource.ON_DEVICE -> "gemini-nano-4-preview"
            InferenceSource.IN_CLOUD -> CLOUD_FALLBACK_MODEL
            else -> null
        }

        val parsed = extractJson(response.text.orEmpty())
        val amountMinor: Int? = if (parsed != null && parsed.has("amountMinor") && !parsed.isNull("amountMinor")) {
            parsed.optInt("amountMinor")
        } else {
            null
        }

        return mapOf(
            "productTitle" to (parsed?.optString("productTitle")?.takeIf { it.isNotBlank() } ?: productTitle),
            "merchantName" to (parsed?.optString("merchantName")?.takeIf { it.isNotBlank() } ?: merchantName),
            "amountMinor" to amountMinor,
            "currency" to (parsed?.optString("currency")?.takeIf { it.length == 3 } ?: currency),
            "suggestedCategory" to (parsed?.optString("suggestedCategory")?.takeIf { it.isNotBlank() } ?: "Shopping"),
            "confidence" to (parsed?.optDouble("confidence", 0.85) ?: 0.85),
            "inferenceSource" to sourceWire,
            "modelName" to modelUsed,
        )
    }

    suspend fun findCheaperOptionsGrounded(
        productTitle: String,
        currency: String,
        currentAmountMinor: Int,
    ): Map<String, Any?> {
        ensureInitialized()
        val major = String.format("%.2f", currentAmountMinor / 100.0)
        val model = Firebase.ai(backend = GenerativeBackend.googleAI()).generativeModel(
            modelName = CLOUD_FALLBACK_MODEL,
            tools = listOf(Tool.googleSearch()),
        )
        val response = model.generateContent(
            "Find 2 to 3 realistic cheaper alternatives for \"$productTitle\" compared to $currency $major. Be concise."
        )
        val gm = response.candidates.firstOrNull()?.groundingMetadata
        val sources = gm?.groundingChunks?.mapNotNull { chunk ->
            val web = chunk.web
            val uri = web?.uri
            if (!uri.isNullOrBlank()) {
                mapOf("title" to (web.title ?: uri), "uri" to uri)
            } else {
                null
            }
        } ?: emptyList()

        return mapOf(
            "summaryText" to response.text.orEmpty(),
            "sources" to sources,
            "searchSuggestionsHtml" to gm?.searchEntryPoint?.renderedContent,
            "modelName" to CLOUD_FALLBACK_MODEL,
        )
    }

    private fun extractJson(raw: String): JSONObject? {
        val start = raw.indexOf('{')
        val end = raw.lastIndexOf('}')
        if (start == -1 || end <= start) return null
        return try {
            JSONObject(raw.substring(start, end + 1))
        } catch (_: Throwable) {
            null
        }
    }
}
