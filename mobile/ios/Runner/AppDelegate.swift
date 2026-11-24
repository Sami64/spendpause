import Flutter
import UIKit
import Vision
#if canImport(FirebaseCore)
import FirebaseCore
#endif
#if canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif
#if canImport(FirebaseAILogic)
import FirebaseAILogic
#endif

/// Native Swift adapter for Firebase AI Logic + Apple Foundation Models + Apple Vision OCR.
///
/// - Uses Apple Vision (VNRecognizeTextRequest) completely on-device to read receipt photos
///   and checkout screenshots before handing extracted text to the model.
/// - Private receipts use on-device Apple Foundation Models only.
/// - Sanitized purchase checks use .hybridModel(primary: systemModel, secondary: cloudModel)
///   when cloud fallback is opted in, and report actual model provenance from
///   `response.rawResponse.modelVersion`.
/// - Online alternatives use a separate cloud request with `.googleSearch()`.
final class SpendPauseAiAdapter {
  static let cloudFallbackModel = "gemini-3.5-flash-lite"
  static let appleOnDeviceModelId = "apple-foundation-models-system-language-model"

  private var appCheckConfigured = false

  func configureAppCheckBeforeFirebase() {
    guard !appCheckConfigured else { return }
    #if canImport(FirebaseAppCheck)
    #if DEBUG
    let providerFactory = AppCheckDebugProviderFactory()
    #else
    let providerFactory = AppAttestProviderFactory()
    #endif
    AppCheck.setAppCheckProviderFactory(providerFactory)
    appCheckConfigured = true
    #endif
  }

  func getDiagnostics() -> [String: Any] {
    #if canImport(FirebaseAILogic)
    if #available(iOS 26.0, *) {
      let available = FirebaseAI.SystemLanguageModel.default.isAvailable
      let reason = String(describing: FirebaseAI.SystemLanguageModel.default.availability)
      return [
        "platform": "ios",
        "localModelAvailable": available,
        "localModelDescription": "Apple Foundation Models: \(reason)",
        "appCheckReady": appCheckConfigured,
      ]
    }
    #endif
    return [
      "platform": "ios",
      "localModelAvailable": false,
      "localModelDescription": "Requires iOS 26+/27 with Apple Intelligence enabled",
      "appCheckReady": appCheckConfigured,
    ]
  }

  /// Runs Apple Vision text recognition completely on-device for a local image file.
  func recognizeTextOnDevice(imagePath: String) async -> String? {
    guard let uiImage = UIImage(contentsOfFile: imagePath),
          let cgImage = uiImage.cgImage else {
      return nil
    }

    return await withCheckedContinuation { continuation in
      let request = VNRecognizeTextRequest { req, _ in
        let observations = req.results as? [VNRecognizedTextObservation] ?? []
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        continuation.resume(returning: lines.isEmpty ? nil : lines.joined(separator: "\n"))
      }
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true

      let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
      do {
        try handler.perform([request])
      } catch {
        continuation.resume(returning: nil)
      }
    }
  }

  func interpretPrivateReceiptLocalOnly(
    rawText: String?,
    imagePath: String?,
    fallbackCurrency: String
  ) async throws -> [String: Any] {
    var combinedText = rawText ?? ""
    if let path = imagePath, !path.isEmpty {
      if let ocrText = await recognizeTextOnDevice(imagePath: path), !ocrText.isEmpty {
        combinedText = combinedText.isEmpty ? ocrText : "\(combinedText)\n\(ocrText)"
      }
    }

    #if canImport(FirebaseAILogic)
    if #available(iOS 26.0, *) {
      let ai = FirebaseAI.firebaseAI(backend: .googleAI())
      let systemModel = FirebaseAI.SystemLanguageModel.default
      guard systemModel.isAvailable else {
        throw NSError(
          domain: "SpendPauseAI",
          code: 1001,
          userInfo: [NSLocalizedDescriptionKey: "Apple Foundation Models unavailable on this device"]
        )
      }
      let session = ai.generativeModelSession(model: systemModel)
      let prompt = """
      Extract private receipt fields on-device.
      Return ONLY valid JSON with keys: merchant, itemSummary, amountMinor (integer minor units, e.g. GH₵80 -> 8000), currency (3-letter ISO, default \(fallbackCurrency)), suggestedCategory (Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other), confidence (0..1).
      Receipt text:
      \(combinedText.prefix(1200))
      """
      let response = try await session.respond(to: prompt)
      let modelVersion = response.rawResponse.modelVersion ?? ""
      let isVerifiedLocal = modelVersion == Self.appleOnDeviceModelId
      let parsed = extractJson(from: response.content)

      return [
        "merchant": (parsed?["merchant"] as? String) ?? "Receipt",
        "itemSummary": (parsed?["itemSummary"] as? String) ?? "",
        "amountMinor": (parsed?["amountMinor"] as? Int) ?? 0,
        "currency": (parsed?["currency"] as? String) ?? fallbackCurrency,
        "suggestedCategory": (parsed?["suggestedCategory"] as? String) ?? "Other",
        "confidence": (parsed?["confidence"] as? Double) ?? 0.85,
        "inferenceSource": isVerifiedLocal ? "ON_DEVICE" : "MANUAL",
        "modelName": isVerifiedLocal ? modelVersion : NSNull(),
      ]
    }
    #endif

    throw NSError(
      domain: "SpendPauseAI",
      code: 1002,
      userInfo: [NSLocalizedDescriptionKey: "FirebaseAILogic / Apple Foundation Models requires iOS 26+"]
    )
  }

  func checkPurchaseHybrid(
    merchantName: String,
    productTitle: String,
    currency: String,
    visibleSummaryText: String,
    imagePath: String?,
    allowCloudFallback: Bool
  ) async throws -> [String: Any] {
    var summary = visibleSummaryText
    let hasImage = !(imagePath ?? "").isEmpty
    if let path = imagePath, !path.isEmpty {
      if let ocrText = await recognizeTextOnDevice(imagePath: path), !ocrText.isEmpty {
        summary = summary.isEmpty ? ocrText : "\(summary)\n\(ocrText)"
      }
    }

    #if canImport(FirebaseAILogic)
    if #available(iOS 26.0, *) {
      let ai = FirebaseAI.firebaseAI(backend: .googleAI())
      let systemModel = FirebaseAI.SystemLanguageModel.default
      let cloudModel = ai.geminiModel(name: Self.cloudFallbackModel)

      let session: GenerativeModelSession
      if allowCloudFallback && !hasImage {
        session = ai.generativeModelSession(
          model: .hybridModel(primary: systemModel, secondary: cloudModel)
        )
      } else {
        session = ai.generativeModelSession(model: systemModel)
      }

      let prompt = """
      Extract purchase check fields as JSON only:
      {"productTitle": string, "merchantName": string, "amountMinor": integer or null, "currency": string, "suggestedCategory": "Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Other", "confidence": 0.0..1.0}
      Merchant: \(merchantName)
      Product: \(productTitle)
      Currency hint: \(currency)
      Summary:
      \(summary.prefix(800))
      """

      let response = try await session.respond(to: prompt)
      let modelVersion = response.rawResponse.modelVersion ?? ""
      let sourceWire: String
      if modelVersion == Self.appleOnDeviceModelId {
        sourceWire = "ON_DEVICE"
      } else if !modelVersion.isEmpty {
        sourceWire = "IN_CLOUD"
      } else {
        sourceWire = "MANUAL"
      }

      let parsed = extractJson(from: response.content)
      return [
        "productTitle": (parsed?["productTitle"] as? String) ?? productTitle,
        "merchantName": (parsed?["merchantName"] as? String) ?? merchantName,
        "amountMinor": parsed?["amountMinor"] ?? NSNull(),
        "currency": (parsed?["currency"] as? String) ?? currency,
        "suggestedCategory": (parsed?["suggestedCategory"] as? String) ?? "Shopping",
        "confidence": (parsed?["confidence"] as? Double) ?? 0.85,
        "inferenceSource": sourceWire,
        "modelName": modelVersion.isEmpty ? NSNull() : modelVersion,
      ]
    }
    #endif

    throw NSError(
      domain: "SpendPauseAI",
      code: 1003,
      userInfo: [NSLocalizedDescriptionKey: "FirebaseAILogic hybrid session unavailable on this OS version"]
    )
  }

  func findCheaperOptionsGrounded(
    productTitle: String,
    currency: String,
    currentAmountMinor: Int
  ) async throws -> [String: Any] {
    #if canImport(FirebaseAILogic)
    let ai = FirebaseAI.firebaseAI(backend: .googleAI())
    let model = ai.generativeModel(
      modelName: Self.cloudFallbackModel,
      tools: [.googleSearch()]
    )
    let major = String(format: "%.2f", Double(currentAmountMinor) / 100.0)
    let response = try await model.generateContent(
      "Find 2 to 3 realistic cheaper alternatives for \"\(productTitle)\" compared to \(currency) \(major). Be concise."
    )
    let gm = response.candidates.first?.groundingMetadata
    var sources: [[String: String]] = []
    for chunk in gm?.groundingChunks ?? [] {
      if let web = chunk.web, let uri = web.uri, !uri.isEmpty {
        sources.append(["title": web.title ?? uri, "uri": uri])
      }
    }
    return [
      "summaryText": response.text ?? "",
      "sources": sources,
      "searchSuggestionsHtml": gm?.searchEntryPoint?.renderedContent ?? NSNull(),
      "modelName": Self.cloudFallbackModel,
    ]
    #else
    throw NSError(
      domain: "SpendPauseAI",
      code: 1004,
      userInfo: [NSLocalizedDescriptionKey: "FirebaseAILogic SDK not linked"]
    )
    #endif
  }

  private func extractJson(from text: String) -> [String: Any]? {
    guard let start = text.firstIndex(of: "{"),
          let end = text.lastIndex(of: "}"),
          start < end else {
      return nil
    }
    let slice = String(text[start...end])
    guard let data = slice.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return nil
    }
    return obj
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let aiAdapter = SpendPauseAiAdapter()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    aiAdapter.configureAppCheckBeforeFirebase()
    #if canImport(FirebaseCore)
    if FirebaseApp.app() == nil,
       Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil {
      FirebaseApp.configure()
    }
    #endif
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "com.spendpause.app/ai_logic",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "DEALLOCATED", message: "AppDelegate unavailable", details: nil))
        return
      }

      switch call.method {
      case "getDiagnostics":
        result(self.aiAdapter.getDiagnostics())

      case "interpretPrivateReceiptLocalOnly":
        let args = call.arguments as? [String: Any] ?? [:]
        Task {
          do {
            let data = try await self.aiAdapter.interpretPrivateReceiptLocalOnly(
              rawText: args["rawText"] as? String,
              imagePath: args["imagePath"] as? String,
              fallbackCurrency: (args["fallbackCurrency"] as? String) ?? "GHS"
            )
            result(data)
          } catch {
            result(FlutterError(code: "LOCAL_RECEIPT_ERROR", message: error.localizedDescription, details: nil))
          }
        }

      case "checkPurchaseHybrid":
        let args = call.arguments as? [String: Any] ?? [:]
        Task {
          do {
            let data = try await self.aiAdapter.checkPurchaseHybrid(
              merchantName: (args["merchantName"] as? String) ?? "Store",
              productTitle: (args["productTitle"] as? String) ?? "Purchase",
              currency: (args["currency"] as? String) ?? "GHS",
              visibleSummaryText: (args["visibleSummaryText"] as? String) ?? "",
              imagePath: args["imagePath"] as? String,
              allowCloudFallback: (args["allowCloudFallback"] as? Bool) ?? false
            )
            result(data)
          } catch {
            result(FlutterError(code: "PURCHASE_CHECK_ERROR", message: error.localizedDescription, details: nil))
          }
        }

      case "findCheaperOptionsGrounded":
        let args = call.arguments as? [String: Any] ?? [:]
        Task {
          do {
            let data = try await self.aiAdapter.findCheaperOptionsGrounded(
              productTitle: (args["productTitle"] as? String) ?? "",
              currency: (args["currency"] as? String) ?? "GHS",
              currentAmountMinor: (args["currentAmountMinor"] as? Int) ?? 0
            )
            result(data)
          } catch {
            result(FlutterError(code: "GROUNDING_ERROR", message: error.localizedDescription, details: nil))
          }
        }

      case "consumePendingSharedContent":
        result(["text": NSNull(), "imagePath": NSNull()])

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
