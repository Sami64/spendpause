import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

@objc private protocol _SpendPauseURLOpener {
  @objc(openURL:options:completionHandler:)
  func spendPauseOpen(_ url: URL, options: [String: Any], completionHandler: ((Bool) -> Void)?)
}

final class ShareViewController: UIViewController {
  private static let appGroupId = "group.com.spendpause.app"
  private var didStartHandling = false
  private var pendingLaunchUrl: URL?

  private let spinner = UIActivityIndicatorView(style: .medium)
  private let titleLabel = UILabel()
  private let previewLabel = UILabel()
  private let openButton = UIButton(type: .system)
  private let closeButton = UIButton(type: .system)

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground

    spinner.translatesAutoresizingMaskIntoConstraints = false
    spinner.startAnimating()

    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.text = "Importing into SpendPause…"
    titleLabel.font = UIFont.preferredFont(forTextStyle: .headline)
    titleLabel.textColor = .label
    titleLabel.textAlignment = .center
    titleLabel.numberOfLines = 0

    previewLabel.translatesAutoresizingMaskIntoConstraints = false
    previewLabel.font = UIFont.preferredFont(forTextStyle: .subheadline)
    previewLabel.textColor = .secondaryLabel
    previewLabel.textAlignment = .center
    previewLabel.numberOfLines = 5
    previewLabel.isHidden = true

    if #available(iOS 15.0, *) {
      var config = UIButton.Configuration.filled()
      config.title = "Open SpendPause"
      config.baseBackgroundColor = UIColor(red: 15/255, green: 118/255, blue: 110/255, alpha: 1)
      openButton.configuration = config
    } else {
      openButton.setTitle("Open SpendPause", for: .normal)
    }
    openButton.translatesAutoresizingMaskIntoConstraints = false
    openButton.isHidden = true
    openButton.addTarget(self, action: #selector(handleOpenTapped), for: .touchUpInside)

    closeButton.translatesAutoresizingMaskIntoConstraints = false
    closeButton.setTitle("Close", for: .normal)
    closeButton.isHidden = true
    closeButton.addTarget(self, action: #selector(handleCloseTapped), for: .touchUpInside)

    let stack = UIStackView(arrangedSubviews: [spinner, titleLabel, previewLabel, openButton, closeButton])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .vertical
    stack.spacing = 12
    stack.alignment = .center
    view.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
      stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
    ])
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !didStartHandling else { return }
    didStartHandling = true
    Task { @MainActor in
      await processIncomingShare()
    }
  }

  @objc private func handleOpenTapped() {
    guard let url = pendingLaunchUrl else {
      extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
      return
    }
    tryOpenHostApp(url) { [weak self] opened in
      if opened {
        self?.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
      } else {
        self?.previewLabel.text = "iOS prevented opening SpendPause automatically from this share sheet. Please switch to SpendPause and tap Import screenshot."
      }
    }
  }

  @objc private func handleCloseTapped() {
    extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
  }

  private func processIncomingShare() async {
    let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
    var sharedText: String?
    var sharedImagePath: String?
    var sharedEmptyImage = false

    for item in items {
      let providers = item.attachments ?? []
      for provider in providers {
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
          if let image = await loadImage(from: provider) {
            if let groupDir = FileManager.default.containerURL(
              forSecurityApplicationGroupIdentifier: Self.appGroupId
            ), let jpeg = image.jpegData(compressionQuality: 0.85) {
              let dest = groupDir.appendingPathComponent(
                "shared_receipt_\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
              )
              try? jpeg.write(to: dest)
              sharedImagePath = dest.path
            } else {
              let ocr = await recognizeTextOnDevice(image: image)
              if let ocr, !ocr.isEmpty {
                sharedText = String(ocr.prefix(2500))
              } else {
                sharedEmptyImage = true
              }
            }
            break
          }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
          if let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier),
             let text = (loaded as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
             !text.isEmpty {
            sharedText = String(text.prefix(2500))
            break
          }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
          if let loaded = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier),
             let url = loaded as? URL {
            sharedText = String(url.absoluteString.prefix(2500))
            break
          }
        }
      }
      if sharedText != nil || sharedImagePath != nil || sharedEmptyImage {
        break
      }
    }

    var components = URLComponents()
    components.scheme = "spendpause"
    components.host = "share"
    var queryItems: [URLQueryItem] = []
    if let sharedImagePath, !sharedImagePath.isEmpty {
      queryItems.append(URLQueryItem(name: "imagePath", value: sharedImagePath))
    }
    if let sharedText, !sharedText.isEmpty {
      queryItems.append(URLQueryItem(name: "text", value: sharedText))
    }
    if sharedEmptyImage {
      queryItems.append(URLQueryItem(name: "emptyImage", value: "1"))
    }
    components.queryItems = queryItems.isEmpty ? nil : queryItems

    guard let targetUrl = components.url else {
      showFallbackCard(
        title: "Nothing readable found to import",
        detail: "Please share a receipt screenshot or payment alert text, or import inside SpendPause."
      )
      return
    }

    pendingLaunchUrl = targetUrl
    tryOpenHostApp(targetUrl) { [weak self] opened in
      guard let self else { return }
      if opened {
        self.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
      } else {
        let preview = sharedEmptyImage
          ? "No readable text found in this image. Open SpendPause to enter details manually."
          : (sharedText?.replacingOccurrences(of: "\n", with: " · ") ?? "Receipt ready to review in SpendPause.")
        self.showFallbackCard(
          title: "Ready to review in SpendPause",
          detail: preview
        )
      }
    }
  }

  private func showFallbackCard(title: String, detail: String) {
    spinner.stopAnimating()
    spinner.isHidden = true
    titleLabel.text = title
    previewLabel.text = detail
    previewLabel.isHidden = false
    openButton.isHidden = pendingLaunchUrl == nil
    closeButton.isHidden = false
  }

  private func loadImage(from provider: NSItemProvider) async -> UIImage? {
    await withCheckedContinuation { continuation in
      provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, _ in
        if let image = item as? UIImage {
          continuation.resume(returning: image)
        } else if let url = item as? URL, let data = try? Data(contentsOf: url) {
          continuation.resume(returning: UIImage(data: data))
        } else if let data = item as? Data {
          continuation.resume(returning: UIImage(data: data))
        } else {
          continuation.resume(returning: nil)
        }
      }
    }
  }

  private func recognizeTextOnDevice(image: UIImage) async -> String? {
    guard let cgImage = image.cgImage else { return nil }
    let orientation = Self.cgOrientation(from: image.imageOrientation)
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

  private func tryOpenHostApp(_ url: URL, completion: @escaping (Bool) -> Void) {
    let openSelector = NSSelectorFromString("openURL:options:completionHandler:")

    // Only invoke openURL:options:completionHandler: on UIApplication (never UIScene,
    // because UIScene expects UIScene.OpenExternalURLOptions rather than NSDictionary).
    if let appCls = NSClassFromString("UIApplication") {
      var responder: UIResponder? = self
      while let current = responder {
        if (current as AnyObject).isKind(of: appCls),
           (current as AnyObject).responds(to: openSelector) {
          (current as AnyObject).spendPauseOpen(url, options: [:]) { success in
            DispatchQueue.main.async {
              completion(success)
            }
          }
          return
        }
        responder = current.next
      }

      if (appCls as AnyObject).responds(to: NSSelectorFromString("sharedApplication")),
         let sharedApp = (appCls as AnyObject).perform(NSSelectorFromString("sharedApplication"))?.takeUnretainedValue(),
         (sharedApp as AnyObject).isKind(of: appCls),
         (sharedApp as AnyObject).responds(to: openSelector) {
        (sharedApp as AnyObject).spendPauseOpen(url, options: [:]) { success in
          DispatchQueue.main.async {
            completion(success)
          }
        }
        return
      }
    }

    if let context = extensionContext {
      context.open(url) { success in
        DispatchQueue.main.async {
          completion(success)
        }
      }
      return
    }

    completion(false)
  }
}
