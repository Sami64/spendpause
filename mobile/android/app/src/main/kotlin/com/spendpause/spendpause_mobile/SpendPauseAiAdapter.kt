package com.spendpause.spendpause_mobile

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.util.Log
import com.google.firebase.Firebase
import com.google.firebase.ai.InferenceMode
import com.google.firebase.ai.InferenceSource
import com.google.firebase.ai.OnDeviceConfig
import com.google.firebase.ai.OnDeviceModelOption
import com.google.firebase.ai.ai
import com.google.firebase.ai.DownloadStatus
import com.google.firebase.ai.OnDeviceModelStatus
import com.google.firebase.ai.type.GenerateContentResponse
import com.google.firebase.ai.type.GenerativeBackend
import com.google.firebase.ai.type.PublicPreviewAPI
import com.google.firebase.ai.type.Tool
import com.google.firebase.ai.type.content
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.io.File

/**
 * Native Kotlin Firebase AI Logic hybrid adapter for Android.
 *
 * - Cascades on-device Gemini Nano model options: PREVIEW (Nano 4 Full) ->
 *   PREVIEW_FAST (Nano 4 Fast) -> STABLE (Nano 3/2), avoiding hard failure when
 *   a phone is not enrolled in AICore Developer Preview (error 606 / Feature 647).
 * - Receipt photos run through Nano directly. The Flutter gateway handles
 *   optional cloud fallback after the user authorizes the upload.
 * - ML Kit text recognition supports the separate checkout-photo flow.
 * - Sanitized purchase checks prefer on-device inference and fall back to
 *   gemini-3.5-flash-lite with App Check when opted in.
 */
@OptIn(PublicPreviewAPI::class)
class SpendPauseAiAdapter(private val context: Context) {

    companion object {
        private const val TAG = "SpendPauseAiAdapter"
        const val CLOUD_FALLBACK_MODEL = "gemini-3.5-flash-lite"
    }

    private val textRecognizer by lazy {
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    private val deviceModel by lazy {
        Firebase.ai(backend = GenerativeBackend.googleAI()).generativeModel(
            modelName = CLOUD_FALLBACK_MODEL,
            onDeviceConfig = OnDeviceConfig(
                mode = InferenceMode.ONLY_ON_DEVICE,
                modelOption = OnDeviceModelOption.STABLE,
            ),
        ).onDeviceExtension
    }
    private var modelDownloadActive = false
    private var modelDownloadSize: Long? = null
    private var modelDownloadBytes = 0L

    suspend fun getDiagnostics(): Map<String, Any?> {
        val status = if (modelDownloadActive) {
            "downloading"
        } else {
            try {
                val extension = deviceModel
                if (extension == null) {
                    "unavailable"
                } else {
                    when (extension.checkStatus()) {
                        OnDeviceModelStatus.AVAILABLE -> "ready"
                        OnDeviceModelStatus.DOWNLOADABLE -> "downloadable"
                        OnDeviceModelStatus.DOWNLOADING -> "downloading"
                        OnDeviceModelStatus.UNAVAILABLE -> "unavailable"
                        else -> "unknown"
                    }
                }
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                Log.w(TAG, "Could not check on-device model status", e)
                "unknown"
            }
        }
        return mapOf(
            "platform" to "android",
            "localModelAvailable" to (status == "ready"),
            "localModelStatus" to status,
            "localModelDescription" to "Gemini Nano",
            "downloadProgress" to modelDownloadSize?.takeIf { modelDownloadActive && it > 0 }
                ?.let { (modelDownloadBytes.toDouble() / it).coerceIn(0.0, 1.0) },
        )
    }

    suspend fun downloadLocalModel() {
        if (modelDownloadActive) return
        modelDownloadActive = true
        modelDownloadBytes = 0
        modelDownloadSize = null
        try {
            val extension = checkNotNull(deviceModel) { "On-device AI unavailable" }
            when (extension.checkStatus()) {
                OnDeviceModelStatus.AVAILABLE, OnDeviceModelStatus.DOWNLOADING -> return
                OnDeviceModelStatus.DOWNLOADABLE -> {
                    extension.download().collect { update ->
                        when (update) {
                            is DownloadStatus.DownloadStarted ->
                                modelDownloadSize = update.bytesToDownload
                            is DownloadStatus.DownloadInProgress ->
                                modelDownloadBytes = update.totalBytesDownloaded
                            is DownloadStatus.DownloadFailed -> throw update.exception
                            else -> Unit
                        }
                    }
                }
                else -> error("On-device AI cannot be downloaded")
            }
        } finally {
            modelDownloadActive = false
        }
    }


    private fun decodeDownscaledBitmap(imagePath: String?): Bitmap? {
        if (imagePath.isNullOrBlank()) return null
        val file = File(imagePath)
        if (!file.exists()) return null

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        val maxDim = maxOf(bounds.outWidth, bounds.outHeight)
        var sampleSize = 1
        while (maxDim / sampleSize > 1600) {
            sampleSize *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        return BitmapFactory.decodeFile(file.absolutePath, opts)
    }

    private suspend fun recognizeTextOnDevice(imagePath: String?, bitmap: Bitmap?): String? {
        return try {
            val image = if (!imagePath.isNullOrBlank() && File(imagePath).exists()) {
                // Uses EXIF orientation automatically for camera photos
                InputImage.fromFilePath(context, Uri.fromFile(File(imagePath)))
            } else if (bitmap != null) {
                InputImage.fromBitmap(bitmap, 0)
            } else {
                return null
            }
            val result = textRecognizer.process(image).await()
            result.text.trim().takeIf { it.isNotEmpty() }
        } catch (e: Throwable) {
            Log.w(TAG, "On-device ML Kit OCR failed: ${e.message}")
            null
        }
    }

    private val onDeviceCandidates = listOf(
        OnDeviceModelOption.PREVIEW to "gemini-nano-4-preview",
        OnDeviceModelOption.PREVIEW_FAST to "gemini-nano-4-fast-preview",
        OnDeviceModelOption.STABLE to "gemini-nano-stable",
    )

    private fun onDeviceModel(option: OnDeviceModelOption) =
        Firebase.ai(backend = GenerativeBackend.googleAI()).generativeModel(
            modelName = CLOUD_FALLBACK_MODEL,
            onDeviceConfig = OnDeviceConfig(
                mode = InferenceMode.ONLY_ON_DEVICE,
                modelOption = option,
            ),
        )

    private suspend fun tryOnDeviceOnlyCascade(
        promptText: String,
        bitmap: Bitmap?,
    ): Pair<GenerateContentResponse, String>? {
        for ((option, label) in onDeviceCandidates) {
            try {
                val model = onDeviceModel(option)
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
                if (response.inferenceSource == InferenceSource.ON_DEVICE) {
                    return response to label
                }
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                Log.w(TAG, "On-device $label unavailable (${e.message}), trying next option")
            }
        }
        return null
    }

    suspend fun askPurchaseCoachLocalOnly(prompt: String): Map<String, String>? =
        withTimeoutOrNull(20_000) {
            val (response, label) = tryOnDeviceOnlyCascade(prompt, null)
                ?: return@withTimeoutOrNull null
            val text = response.text?.trim()?.takeIf { it.isNotEmpty() }
                ?: return@withTimeoutOrNull null
            mapOf("text" to text, "modelName" to (response.modelVersion?.takeIf { it.isNotBlank() } ?: label))
        }

    private suspend fun receiptModelFailure(): String? = withTimeoutOrNull(2500) {
        val statuses = onDeviceCandidates.map { (option, _) ->
            try {
                onDeviceModel(option).onDeviceExtension?.checkStatus()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                null
            }
        }
        when {
            statuses.all { it == OnDeviceModelStatus.UNAVAILABLE } -> "unavailable"
            OnDeviceModelStatus.AVAILABLE !in statuses && statuses.any {
                it == OnDeviceModelStatus.DOWNLOADABLE || it == OnDeviceModelStatus.DOWNLOADING
            } -> "notReady"
            else -> null
        }
    }

    suspend fun interpretPrivateReceiptLocalOnly(
        rawText: String?,
        imagePath: String?,
        fallbackCurrency: String,
    ): Map<String, Any?> {

        val bitmap = when {
            imagePath.isNullOrBlank() -> null
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.P -> {
                ImageDecoder.decodeBitmap(ImageDecoder.createSource(File(imagePath))) { decoder, info, _ ->
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val maxDimension = maxOf(info.size.width, info.size.height)
                    if (maxDimension > 1600) {
                        val scale = 1600.0 / maxDimension
                        decoder.setTargetSize(
                            (info.size.width * scale).toInt().coerceAtLeast(1),
                            (info.size.height * scale).toInt().coerceAtLeast(1),
                        )
                    }
                }
            }
            else -> decodeDownscaledBitmap(imagePath)
        }
        val receiptText = rawText.orEmpty().trim()
        if ((!imagePath.isNullOrBlank() && bitmap == null) ||
            (bitmap == null && receiptText.isEmpty())
        ) {
            return mapOf("inferenceSource" to "MANUAL")
        }

        val promptText = buildString {
            appendLine("Extract private receipt fields on-device from ONLY the provided input.")
            appendLine("Return ONLY JSON: {\"isReceipt\": boolean (false if unrelated to a receipt, checkout, price tag, invoice, bill, or payment alert), \"merchant\": string, \"itemSummary\": string, \"essentialSummary\": string (one concise sentence summarizing ONLY the essential transaction details like \"Debit Alert: GHS 80.00 spent at Makola Fresh Mart on 2026-11-21 via Bank Card. Ref: TXN-882104.\"), \"amountMinor\": integer, \"currency\": string (3-letter ISO code), \"suggestedCategory\": \"Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other\", \"confidence\": 0.0..1.0}")
            appendLine("For merchant, prefer the purchased item or subscription name for a single-item receipt, otherwise use the seller. Never use a customer name, billing address, or street address. Use null if uncertain. Categorize the purchase itself; ignore billing section keywords.")
            appendLine("Use the amount paid or final total, or the displayed price for a single price tag. Ignore subtotals, other line-item prices, and balances. Convert the amount to integer minor units. Default currency: $fallbackCurrency. Never invent numbers.")
            if (receiptText.isNotBlank()) {
                appendLine("Receipt text:")
                appendLine(receiptText.take(1400))
            }
        }

        val result = tryOnDeviceOnlyCascade(promptText, bitmap)
        val parsed = result?.first?.text?.let(::extractJson)
        if (parsed != null) {
            return mapOf(
                "isReceipt" to parsed.optBoolean("isReceipt", true),
                "merchant" to parsed.optString("merchant"),
                "itemSummary" to parsed.optString("itemSummary"),
                "essentialSummary" to parsed.optString("essentialSummary"),
                "amountMinor" to parsed.optInt("amountMinor", -1).takeIf { it > 0 },
                "currency" to parsed.optString("currency").takeIf { it.length == 3 },
                "suggestedCategory" to parsed.optString("suggestedCategory"),
                "confidence" to parsed.optDouble("confidence", 0.0),
                "inferenceSource" to "ON_DEVICE",
                "modelName" to result.second,
            )
        }

        return mapOf(
            "inferenceSource" to "MANUAL",
            "localPhotoFailure" to if (result == null && bitmap != null) receiptModelFailure() else null,
        )
    }

    suspend fun checkPurchaseHybrid(
        merchantName: String,
        productTitle: String,
        currency: String,
        visibleSummaryText: String,
        imagePath: String?,
        allowCloudFallback: Boolean,
        cloudModelName: String,
    ): Map<String, Any?> {

        val bitmap = decodeDownscaledBitmap(imagePath)
        val ocrText = if (bitmap != null || !imagePath.isNullOrBlank()) {
            recognizeTextOnDevice(imagePath, bitmap)
        } else {
            null
        }
        val combinedSummary = listOfNotNull(
            visibleSummaryText.trim().takeIf { it.isNotEmpty() },
            ocrText?.trim()?.takeIf { it.isNotEmpty() },
        ).joinToString("\n")

        val promptText = buildString {
            appendLine("Extract purchase check fields as JSON only from the provided summary:")
            appendLine("{\"productTitle\": string, \"merchantName\": string, \"amountMinor\": integer or null, \"currency\": string, \"suggestedCategory\": \"Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other\", \"confidence\": 0.0..1.0}")
            appendLine("Multiply the exact total price by 100 to get integer minor units. Never invent numbers.")
            appendLine("Merchant: $merchantName")
            appendLine("Product: $productTitle")
            appendLine("Currency hint: $currency")
            appendLine("Visible summary:\n${combinedSummary.take(1000)}")
        }

        // 1. Try on-device Gemini Nano cascade first (handles both photo and text locally)
        val localNano = if (bitmap != null) {
            tryOnDeviceOnlyCascade(promptText, bitmap)
                ?: if (combinedSummary.isNotBlank()) tryOnDeviceOnlyCascade(promptText, null) else null
        } else {
            tryOnDeviceOnlyCascade(promptText, null)
        }

        val deterministicFallback = parseReceiptDeterministically(combinedSummary, currency)

        if (localNano != null) {
            val (response, modelLabel) = localNano
            val parsed = extractJson(response.text.orEmpty())
            val amountMinor: Int? = if (parsed != null && parsed.has("amountMinor") && !parsed.isNull("amountMinor")) {
                parsed.optInt("amountMinor").takeIf { it > 0 }
            } else {
                deterministicFallback.amountMinor.takeIf { it > 0 }
            }
            return mapOf(
                "productTitle" to (parsed?.optString("productTitle")?.takeIf { it.isNotBlank() } ?: productTitle),
                "merchantName" to (parsed?.optString("merchantName")?.takeIf { it.isNotBlank() } ?: merchantName),
                "amountMinor" to amountMinor,
                "currency" to (parsed?.optString("currency")?.takeIf { it.length == 3 } ?: deterministicFallback.currency),
                "suggestedCategory" to (parsed?.optString("suggestedCategory")?.takeIf { it.isNotBlank() } ?: deterministicFallback.category),
                "confidence" to (parsed?.optDouble("confidence", 0.85) ?: 0.85),
                "inferenceSource" to "ON_DEVICE",
                "modelName" to modelLabel,
                "extractedText" to combinedSummary,
            )
        }

        // 2. If opted in and no raw image is sent (text-only sanitized summary), run Firebase AI Logic cloud fallback
        if (allowCloudFallback && bitmap == null) {
            val cloudModel = Firebase.ai(backend = GenerativeBackend.googleAI()).generativeModel(
                modelName = cloudModelName,
                onDeviceConfig = OnDeviceConfig(
                    mode = InferenceMode.PREFER_ON_DEVICE,
                    modelOption = OnDeviceModelOption.STABLE,
                ),
            )
            val response = cloudModel.generateContent(promptText)
            val sourceWire = when (response.inferenceSource) {
                InferenceSource.ON_DEVICE -> "ON_DEVICE"
                InferenceSource.IN_CLOUD -> "IN_CLOUD"
                else -> "MANUAL"
            }
            val parsed = extractJson(response.text.orEmpty())
            val amountMinor: Int? = if (parsed != null && parsed.has("amountMinor") && !parsed.isNull("amountMinor")) {
                parsed.optInt("amountMinor").takeIf { it > 0 }
            } else {
                deterministicFallback.amountMinor.takeIf { it > 0 }
            }
            return mapOf(
                "productTitle" to (parsed?.optString("productTitle")?.takeIf { it.isNotBlank() } ?: productTitle),
                "merchantName" to (parsed?.optString("merchantName")?.takeIf { it.isNotBlank() } ?: merchantName),
                "amountMinor" to amountMinor,
                "currency" to (parsed?.optString("currency")?.takeIf { it.length == 3 } ?: deterministicFallback.currency),
                "suggestedCategory" to (parsed?.optString("suggestedCategory")?.takeIf { it.isNotBlank() } ?: deterministicFallback.category),
                "confidence" to (parsed?.optDouble("confidence", 0.85) ?: 0.85),
                "inferenceSource" to sourceWire,
                "modelName" to when (sourceWire) {
                    "IN_CLOUD" -> cloudModelName
                    "ON_DEVICE" -> "gemini-nano-stable"
                    else -> null
                },
                "fallbackReason" to if (sourceWire == "IN_CLOUD") {
                    "The on-device check could not be completed."
                } else null,
                "extractedText" to combinedSummary,
            )
        }

        // 3. Local OCR / manual review fallback (private photo never leaves device)
        return mapOf(
            "productTitle" to if (productTitle.isNotBlank() && productTitle != "Purchase check") productTitle else deterministicFallback.merchant,
            "merchantName" to merchantName,
            "amountMinor" to deterministicFallback.amountMinor.takeIf { it > 0 },
            "currency" to deterministicFallback.currency,
            "suggestedCategory" to deterministicFallback.category,
            "confidence" to if (deterministicFallback.amountMinor > 0) 0.6 else 0.0,
            "inferenceSource" to "MANUAL",
            "modelName" to null,
            "extractedText" to combinedSummary,
        )
    }

    suspend fun findCheaperOptionsGrounded(
        productTitle: String,
        currency: String,
        currentAmountMinor: Int,
    ): Map<String, Any?> {
        val major = String.format("%.2f", currentAmountMinor / 100.0)
        val model = Firebase.ai(backend = GenerativeBackend.googleAI()).generativeModel(
            modelName = CLOUD_FALLBACK_MODEL,
            tools = listOf(Tool.googleSearch()),
        )
        val response = model.generateContent(
            "Find 2 to 3 realistic cheaper alternatives for \"$productTitle\" compared to $currency $major. Use one short line per option. Include the price when available. Skip the introduction and recap."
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

    private data class DeterministicReceipt(
        val merchant: String,
        val amountMinor: Int,
        val currency: String,
        val category: String,
    )

    private fun parseReceiptDeterministically(
        text: String,
        fallbackCurrency: String,
    ): DeterministicReceipt {
        if (text.isBlank()) {
            return DeterministicReceipt("Receipt entry", 0, fallbackCurrency, "Other")
        }

        val lines = text.lines().map { it.trim() }.filter { it.isNotEmpty() }
        val currency = when {
            Regex("GH[₵¢]|GHS|cedi", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "GHS"
            Regex("USD|\\$", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "USD"
            Regex("EUR|€", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "EUR"
            Regex("GBP|£", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "GBP"
            Regex("NGN|₦", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "NGN"
            Regex("KES|KSh", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "KES"
            else -> fallbackCurrency.uppercase()
        }

        val moneyRegex = Regex("(?:GH[₵¢]|GHS|USD|EUR|GBP|NGN|KES|KSh|\\$|€|£|₦)?\\s*(\\d{1,3}(?:,\\d{3})*|\\d+)\\.(\\d{2})")
        val priorityLineRegex = Regex("\\b(grand\\s+total|order\\s+total|total\\s+paid|amount\\s+due|amount|paid|debit|sent|payment|spent|total|net\\s+payable)\\b", RegexOption.IGNORE_CASE)
        val balanceLineRegex = Regex("\\b(balance|available|remaining|bal)\\b", RegexOption.IGNORE_CASE)

        fun cleanLine(line: String): String = line
            .replace(Regex("\\b\\d{1,2}:\\d{2}(?::\\d{2})?\\s*(?:[AP]M)?\\b", RegexOption.IGNORE_CASE), " ")
            .replace(Regex("\\b\\d{4}[-/]\\d{1,2}[-/]\\d{1,2}\\b"), " ")
            .replace(Regex("\\b\\d{1,2}[-/]\\d{1,2}[-/]\\d{2,4}\\b"), " ")
            .replace(Regex("\\b(?:ref|txn|id|receipt)\\s*[:#-]?\\s*[A-Z0-9-]+\\b", RegexOption.IGNORE_CASE), " ")

        var detectedMinor = 0
        // Prefer non-balance lines explicitly labelled Total / Amount / Paid / Debit / Payment
        for (i in lines.indices.reversed()) {
            val line = lines[i]
            if (priorityLineRegex.containsMatchIn(line) && !balanceLineRegex.containsMatchIn(line) && !line.contains("subtotal", ignoreCase = true)) {
                val m = moneyRegex.find(cleanLine(line)) ?: lines.getOrNull(i + 1)?.takeIf { !balanceLineRegex.containsMatchIn(it) }?.let { moneyRegex.find(cleanLine(it)) }
                if (m != null) {
                    val major = m.groupValues[1].replace(",", "").toIntOrNull() ?: 0
                    val minor = m.groupValues[2].toIntOrNull() ?: 0
                    detectedMinor = major * 100 + minor
                    if (detectedMinor > 0) break
                }
            }
        }

        // Otherwise pick the first explicit decimal or currency amount on non-balance lines
        if (detectedMinor == 0) {
            val nonBalanceText = lines.filterNot { balanceLineRegex.containsMatchIn(it) }.joinToString("\n") { cleanLine(it) }
            val allAmounts = moneyRegex.findAll(nonBalanceText).mapNotNull { m ->
                val major = m.groupValues[1].replace(",", "").toIntOrNull() ?: return@mapNotNull null
                val minor = m.groupValues[2].toIntOrNull() ?: 0
                major * 100 + minor
            }.filter { it > 0 }.toList()
            if (allAmounts.isNotEmpty()) {
                detectedMinor = allAmounts.first()
            } else {
                val wholeRegex = Regex("(?:GH[₵¢]|GHS|USD|EUR|GBP|\\$|€|£)\\s*(\\d{1,6})")
                detectedMinor = wholeRegex.findAll(nonBalanceText).mapNotNull {
                    it.groupValues[1].toIntOrNull()?.times(100)
                }.firstOrNull { it > 0 } ?: 0
            }
        }

        // Pick merchant hint (skip status bar and boilerplate headers)
        val labeledMerchant = Regex("(?:merchant|store|vendor|paid to|sent to|recipient)\\s*[:\\-]\\s*([^\\n]{2,40})", RegexOption.IGNORE_CASE)
            .find(text)?.groupValues?.get(1)?.trim()
        val atMerchant = Regex("(?:at|to|from)\\s+([A-Za-z][A-Za-z0-9 &.\\-]{1,39}?)(?:\\s+on\\b|\\s+via\\b|[.\\n]|$)", RegexOption.IGNORE_CASE)
            .find(text)?.groupValues?.get(1)?.trim()
        val skipHeaderRegex = Regex("^(\\d{1,2}:\\d{2}(\\s?[AP]M)?|5G|LTE|Wi-?Fi|\\d{1,3}%|Done|Back|Close|Cancel|receipt|tax\\s+invoice|invoice|order\\s+summary|payment|transaction|details|success|completed)$", RegexOption.IGNORE_CASE)
        val merchant = labeledMerchant ?: atMerchant ?: lines.firstOrNull { line ->
            line.length in 2..48 &&
                !Regex("^[\\d\\s.,:/-]+$").matches(line) &&
                !skipHeaderRegex.matches(line)
        }?.take(48) ?: "Receipt entry"

        val lower = text.lowercase()
        val category = when {
            Regex("mart|market|grocer|supermarket|produce|fresh|food|melcom|shoprite").containsMatchIn(lower) -> "Groceries"
            Regex("bolt|uber|ride|fuel|shell|totalenergies|goil|transport|taxi").containsMatchIn(lower) -> "Transport"
            Regex("ecg|water|bill|electric|internet|mtn|telecel|vodafone|utility|prepaid").containsMatchIn(lower) -> "Bills & Utilities"
            Regex("cafe|restaurant|kfc|pizza|burger|lunch|dinner|coffee|kitchen").containsMatchIn(lower) -> "Dining"
            Regex("pharmacy|clinic|hospital|med|health").containsMatchIn(lower) -> "Health"
            Regex("earbud|sneaker|shoe|lamp|shirt|electronics|amazon|microsoft|store|mall").containsMatchIn(lower) -> "Shopping"
            else -> "Other"
        }

        return DeterministicReceipt(merchant, detectedMinor, currency, category)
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
