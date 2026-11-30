import Flutter
import ImageIO
import UIKit
import UserNotifications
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
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Native Swift adapter for Apple Vision OCR + Apple Foundation Models + Firebase AI Logic.
///
/// - Uses Apple Vision (VNRecognizeTextRequest) completely on-device to read receipt photos
///   and checkout screenshots before handing extracted text to the model (or deterministic
///   local fallback if Foundation Models isn't available).
/// - Private receipts use on-device inference only and always preserve extracted OCR text.
/// - Sanitized purchase checks use .hybridModel(primary: systemModel, secondary: cloudModel)
///   when cloud fallback is opted in, and report actual model provenance.
/// - Online alternatives use a separate cloud request with `.googleSearch()`.
final class SpendPauseAiAdapter {
  static let cloudFallbackModel = "gemini-3.5-flash-lite"
  static let appleOnDeviceModelId = "apple-foundation-models-system-language-model"

  private var appCheckConfigured = false

  func bundledAppCheckDebugToken() -> String? {
    #if DEBUG
    guard let url = Bundle.main.url(forResource: "SpendPauseAppCheckDebugToken", withExtension: "txt"),
          let token = try? String(contentsOf: url, encoding: .utf8),
          !token.isEmpty else { return nil }
    return token
    #else
    return nil
    #endif
  }

  func configureAppCheckBeforeFirebase() {
    guard !appCheckConfigured else { return }
    #if canImport(FirebaseAppCheck)
    #if DEBUG || SPENDPAUSE_APP_CHECK_DEBUG
    if let token = bundledAppCheckDebugToken() {
      setenv("FIRAAppCheckDebugToken", token, 1)
    }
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
        "localModelDescription": "Apple Foundation Models (FirebaseAI): \(reason)",
        "appCheckReady": appCheckConfigured,
      ]
    }
    #elseif canImport(FoundationModels)
    if #available(iOS 26.0, *) {
      let available = SystemLanguageModel.default.isAvailable
      let reason = String(describing: SystemLanguageModel.default.availability)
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
      "localModelDescription": "Apple Vision OCR active; Apple Foundation Models requires iOS 26+ with Apple Intelligence",
      "appCheckReady": appCheckConfigured,
    ]
  }

  private static func cgOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch orientation {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }

  /// Runs Apple Vision text recognition completely on-device for a local image file.
  func recognizeTextOnDevice(imagePath: String) async -> String? {
    guard let uiImage = UIImage(contentsOfFile: imagePath),
          let cgImage = uiImage.cgImage else {
      return nil
    }
    let orientation = Self.cgOrientation(from: uiImage.imageOrientation)

    return await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let request = VNRecognizeTextRequest { req, _ in
          let observations = req.results as? [VNRecognizedTextObservation] ?? []
          let lines = observations.compactMap { $0.topCandidates(1).first?.string }
          continuation.resume(returning: lines.isEmpty ? nil : lines.joined(separator: "\n"))
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        do {
          try handler.perform([request])
        } catch {
          continuation.resume(returning: nil)
        }
      }
    }
  }

  private func runOnDevicePrompt(_ prompt: String) async throws -> (content: String, modelVersion: String)? {
    #if canImport(FirebaseAILogic)
    if #available(iOS 26.0, *) {
      let ai = FirebaseAI.firebaseAI(backend: .googleAI())
      let systemModel = FirebaseAI.SystemLanguageModel.default
      guard systemModel.isAvailable else { return nil }
      let session = ai.generativeModelSession(model: systemModel)
      let response = try await session.respond(to: prompt)
      let modelVersion = response.rawResponse.modelVersion ?? ""
      return (response.content, modelVersion.isEmpty ? Self.appleOnDeviceModelId : modelVersion)
    }
    #elseif canImport(FoundationModels)
    if #available(iOS 26.0, *) {
      let systemModel = SystemLanguageModel.default
      guard systemModel.isAvailable else { return nil }
      let session = LanguageModelSession(model: systemModel)
      let response = try await session.respond(to: prompt)
      return (response.content, Self.appleOnDeviceModelId)
    }
    #endif
    return nil
  }

  func askPurchaseCoachLocalOnly(_ prompt: String) async throws -> [String: String]? {
    guard let response = try await runOnDevicePrompt(prompt),
          response.modelVersion == Self.appleOnDeviceModelId else {
      return nil
    }
    return ["text": response.content, "modelName": response.modelVersion]
  }

  func interpretPrivateReceiptLocalOnly(
    rawText: String?,
    imagePath: String?,
    fallbackCurrency: String
  ) async -> [String: Any] {
    var combinedText = (rawText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var usedVisionOcr = false
    if let path = imagePath, !path.isEmpty {
      if let ocrText = await recognizeTextOnDevice(imagePath: path)?
        .trimmingCharacters(in: .whitespacesAndNewlines), !ocrText.isEmpty {
        combinedText = combinedText.isEmpty ? ocrText : "\(combinedText)\n\(ocrText)"
        usedVisionOcr = true
      }
    }

    if combinedText.isEmpty {
      return [
        "extractedText": "",
        "inferenceSource": "MANUAL",
        "statusNote": "No readable text found in image. Enter details manually.",
      ]
    }

    let prompt = """
    Extract private receipt or payment alert fields on-device.
    For merchant, prefer the purchased item or subscription name for a single-item receipt; otherwise use the seller. Never use a customer name, billing address, or street address. Return null if uncertain. Categorize the purchase itself and ignore billing section keywords.
    If the amount is written in both words and digits (such as "ONE HUNDRED AND FIFTY THREE GHANA CEDIS" and "153"), trust the words to get the exact numeric amount.
    Return ONLY valid JSON with keys: isReceipt (boolean: false if the text is unrelated to a receipt, invoice, bill, or payment alert), merchant, itemSummary, essentialSummary (one concise sentence summarizing ONLY the essential transaction details like "Debit Alert: GHS 80.00 spent at Makola Fresh Mart on 2026-11-21 via Bank Card. Ref: TXN-882104.", omitting phone status bar, balances, and UI clutter), amount (numeric total in major currency units, e.g. 153 or 80.00 or 12.50; DO NOT multiply by 100), currency (3-letter ISO, default \(fallbackCurrency)), suggestedCategory (Groceries|Shopping|Transport|Dining|Bills & Utilities|Health|Entertainment|Income|Refund|Other), confidence (0..1).
    Receipt text:
    \(combinedText.prefix(1800))
    """

    if let llmResult = try? await runOnDevicePrompt(prompt),
       let parsed = extractJson(from: llmResult.content) {
      let isVerifiedLocal = llmResult.modelVersion == Self.appleOnDeviceModelId
      let parsedAmountMinor: Int
      if let amountDouble = parsed["amount"] as? Double, amountDouble > 0 {
        parsedAmountMinor = Int((amountDouble * 100.0).rounded())
      } else if let amountInt = parsed["amount"] as? Int, amountInt > 0 {
        parsedAmountMinor = amountInt * 100
      } else if let amountStr = parsed["amount"] as? String,
                let amountDouble = Double(amountStr.trimmingCharacters(in: .whitespacesAndNewlines)),
                amountDouble > 0 {
        parsedAmountMinor = Int((amountDouble * 100.0).rounded())
      } else {
        parsedAmountMinor = (parsed["amountMinor"] as? Int) ?? 0
      }
      var result: [String: Any] = [
        "isReceipt": (parsed["isReceipt"] as? Bool) ?? true,
        "merchant": (parsed["merchant"] as? String) ?? "",
        "itemSummary": (parsed["itemSummary"] as? String) ?? "",
        "essentialSummary": (parsed["essentialSummary"] as? String) ?? "",
        "amountMinor": parsedAmountMinor,
        "currency": (parsed["currency"] as? String) ?? fallbackCurrency,
        "suggestedCategory": (parsed["suggestedCategory"] as? String) ?? "Other",
        "confidence": (parsed["confidence"] as? Double) ?? 0.85,
        "extractedText": combinedText,
        "inferenceSource": isVerifiedLocal ? "ON_DEVICE" : "MANUAL",
        "modelName": isVerifiedLocal ? llmResult.modelVersion : NSNull(),
      ]
      if usedVisionOcr {
        result["ocrEngine"] = "apple-vision"
      }
      return result
    }

    // Preserve Apple Vision OCR text so Flutter's deterministic parser can pre-fill fields locally.
    var fallback: [String: Any] = [
      "extractedText": combinedText,
      "inferenceSource": "MANUAL",
      "statusNote": "Text read on-device with Apple Vision. Review the extracted fields before confirming.",
    ]
    if usedVisionOcr {
      fallback["ocrEngine"] = "apple-vision"
    }
    return fallback
  }

  func checkPurchaseHybrid(
    merchantName: String,
    productTitle: String,
    currency: String,
    visibleSummaryText: String,
    imagePath: String?,
    allowCloudFallback: Bool,
    cloudModelName: String
  ) async throws -> [String: Any] {
    var summary = visibleSummaryText.trimmingCharacters(in: .whitespacesAndNewlines)
    let hasImage = !(imagePath ?? "").isEmpty
    if let path = imagePath, !path.isEmpty {
      if let ocrText = await recognizeTextOnDevice(imagePath: path)?
        .trimmingCharacters(in: .whitespacesAndNewlines), !ocrText.isEmpty {
        summary = summary.isEmpty ? ocrText : "\(summary)\n\(ocrText)"
      }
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

    #if canImport(FirebaseAILogic)
    if #available(iOS 26.0, *) {
      let ai = FirebaseAI.firebaseAI(backend: .googleAI())
      let systemModel = FirebaseAI.SystemLanguageModel.default
      let cloudModel = ai.geminiModel(name: cloudModelName)

      let session: GenerativeModelSession
      let usesHybrid = allowCloudFallback && !hasImage
      let localAvailable = systemModel.isAvailable
      if usesHybrid {
        session = ai.generativeModelSession(
          model: .hybridModel(primary: systemModel, secondary: cloudModel)
        )
      } else {
        session = ai.generativeModelSession(model: systemModel)
      }

      let response = try await session.respond(to: prompt)
      let modelVersion = response.rawResponse.modelVersion ?? ""
      let sourceWire: String
      if !usesHybrid || modelVersion == Self.appleOnDeviceModelId {
        sourceWire = "ON_DEVICE"
      } else if modelVersion.hasPrefix("gemini-") {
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
        "extractedText": summary,
        "inferenceSource": sourceWire,
        "modelName": sourceWire == "ON_DEVICE" ? Self.appleOnDeviceModelId :
          (sourceWire == "IN_CLOUD" ? modelVersion : NSNull()),
        "fallbackReason": sourceWire == "IN_CLOUD" && !localAvailable ?
          "Apple Foundation Models was unavailable." : NSNull(),
      ]
    }
    #endif

    if let llmResult = try? await runOnDevicePrompt(prompt),
       let parsed = extractJson(from: llmResult.content) {
      let isVerifiedLocal = llmResult.modelVersion == Self.appleOnDeviceModelId
      return [
        "productTitle": (parsed["productTitle"] as? String) ?? productTitle,
        "merchantName": (parsed["merchantName"] as? String) ?? merchantName,
        "amountMinor": parsed["amountMinor"] ?? NSNull(),
        "currency": (parsed["currency"] as? String) ?? currency,
        "suggestedCategory": (parsed["suggestedCategory"] as? String) ?? "Shopping",
        "confidence": (parsed["confidence"] as? Double) ?? 0.85,
        "extractedText": summary,
        "inferenceSource": isVerifiedLocal ? "ON_DEVICE" : "MANUAL",
        "modelName": isVerifiedLocal ? llmResult.modelVersion : NSNull(),
      ]
    }

    // If an image was provided (local-only) or cloud fallback is disabled, return OCR text for local parsing.
    if hasImage || !allowCloudFallback {
      return [
        "productTitle": productTitle,
        "merchantName": merchantName,
        "amountMinor": NSNull(),
        "currency": currency,
        "suggestedCategory": "Shopping",
        "confidence": 0.5,
        "extractedText": summary,
        "inferenceSource": "MANUAL",
        "modelName": NSNull(),
      ]
    }

    // Text-only with allowCloudFallback=true: let Dart FirebaseAI fallback handle cloud inference.
    throw NSError(
      domain: "SpendPauseAI",
      code: 1003,
      userInfo: [NSLocalizedDescriptionKey: "On-device model unavailable; delegating sanitized text check to Dart cloud fallback"]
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
      "Find 2 to 3 realistic cheaper alternatives for \"\(productTitle)\" compared to \(currency) \(major). Use one short line per option. Include the price when available. Skip the introduction and recap."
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
  private var pendingSharedText: String?
  private var pendingSharedImagePath: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    aiAdapter.configureAppCheckBeforeFirebase()
    #if canImport(FirebaseCore)
    if FirebaseApp.app() == nil,
       Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil {
      FirebaseApp.configure()
    }
    #endif
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if handleIncomingShareURL(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  @discardableResult
  func handleIncomingShareURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "spendpause",
          url.host?.lowercased() == "share",
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return false
    }
    let items = components.queryItems ?? []
    let imagePath = items.first(where: { $0.name == "imagePath" })?.value
    let text = items.first(where: { $0.name == "text" })?.value
    if let imagePath, let group = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: "group.com.spendpause.app"
    ) {
      let file = URL(fileURLWithPath: imagePath).resolvingSymlinksInPath()
      let root = group.resolvingSymlinksInPath()
      if file.deletingLastPathComponent().path == root.path,
         file.lastPathComponent.hasPrefix("shared_receipt_"),
         file.pathExtension == "jpg" {
        pendingSharedImagePath = file.path
      }
    }

    if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      pendingSharedText = text
    }
    return true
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
      case "getIOSAppCheckDebugToken":
        result(self.aiAdapter.bundledAppCheckDebugToken())

      case "getDiagnostics":
        result(self.aiAdapter.getDiagnostics())

      case "interpretPrivateReceiptLocalOnly":
        let args = call.arguments as? [String: Any] ?? [:]
        Task { @MainActor in
          let data = await self.aiAdapter.interpretPrivateReceiptLocalOnly(
            rawText: args["rawText"] as? String,
            imagePath: args["imagePath"] as? String,
            fallbackCurrency: (args["fallbackCurrency"] as? String) ?? "GHS"
          )
          result(data)
        }

      case "askPurchaseCoachLocalOnly":
        guard let args = call.arguments as? [String: Any],
              let prompt = args["prompt"] as? String, !prompt.isEmpty else {
          result(FlutterError(code: "INVALID_COACH_PROMPT", message: "A question is required.", details: nil))
          return
        }
        Task { @MainActor in
          do {
            let answer = try await self.aiAdapter.askPurchaseCoachLocalOnly(prompt)
            result(answer)
          } catch {
            result(FlutterError(code: "LOCAL_COACH_ERROR", message: "The local model could not answer.", details: nil))
          }
        }

      case "checkPurchaseHybrid":
        let args = call.arguments as? [String: Any] ?? [:]
        Task { @MainActor in
          do {
            let data = try await self.aiAdapter.checkPurchaseHybrid(
              merchantName: (args["merchantName"] as? String) ?? "Store",
              productTitle: (args["productTitle"] as? String) ?? "Purchase",
              currency: (args["currency"] as? String) ?? "GHS",
              visibleSummaryText: (args["visibleSummaryText"] as? String) ?? "",
              imagePath: args["imagePath"] as? String,
              allowCloudFallback: (args["allowCloudFallback"] as? Bool) ?? false,
              cloudModelName: (args["cloudModelName"] as? String) ?? SpendPauseAiAdapter.cloudFallbackModel
            )
            result(data)
          } catch {
            result(FlutterError(code: "PURCHASE_CHECK_ERROR", message: error.localizedDescription, details: nil))
          }
        }

      case "findCheaperOptionsGrounded":
        let args = call.arguments as? [String: Any] ?? [:]
        Task { @MainActor in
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
        let payload: [String: Any] = [
          "text": pendingSharedText ?? NSNull(),
          "imagePath": pendingSharedImagePath ?? NSNull(),
        ]
        pendingSharedText = nil
        pendingSharedImagePath = nil
        result(payload)

      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let notifChannel = FlutterMethodChannel(
      name: "com.spendpause.app/notifications",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    notifChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleNotificationCall(call: call, result: result)
    }
  }

  private func handleNotificationCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "requestPermission":
      center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
        DispatchQueue.main.async {
          result(granted)
        }
      }

    case "showNotification":
      let id = (args["id"] as? String) ?? UUID().uuidString
      let title = (args["title"] as? String) ?? "SpendPause"
      let body = (args["body"] as? String) ?? ""
      enqueueLocalNotification(id: id, title: title, body: body, delaySeconds: 0.5, result: result)

    case "scheduleNotification":
      let id = (args["id"] as? String) ?? UUID().uuidString
      let title = (args["title"] as? String) ?? "SpendPause"
      let body = (args["body"] as? String) ?? ""
      let millis = (args["triggerAtMillis"] as? NSNumber)?.doubleValue ?? 0
      let delaySeconds = max(1.0, (millis / 1000.0) - Date().timeIntervalSince1970)
      enqueueLocalNotification(id: id, title: title, body: body, delaySeconds: delaySeconds, result: result)

    case "cancelNotification":
      if let id = args["id"] as? String, !id.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
      }
      result(nil)

    case "cancelAllNotifications":
      center.removeAllPendingNotificationRequests()
      center.removeAllDeliveredNotifications()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func enqueueLocalNotification(
    id: String,
    title: String,
    body: String,
    delaySeconds: TimeInterval,
    result: @escaping FlutterResult
  ) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default

    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delaySeconds, repeats: false)
    let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    UNUserNotificationCenter.current().add(request) { error in
      DispatchQueue.main.async {
        if let error {
          result(FlutterError(code: "NOTIF_ERROR", message: error.localizedDescription, details: nil))
        } else {
          result(nil)
        }
      }
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound, .list])
  }
}
