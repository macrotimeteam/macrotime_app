import ARKit
import Flutter
import FoundationModels
import ImageIO
import UIKit
import Vision
import simd

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MacroTimeFoodVision") else {
      return
    }

    let channel = FlutterMethodChannel(
      name: "macrotime/food_vision", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      if call.method == "supportsMeasurement" {
        result(ARWorldTrackingConfiguration.isSupported)
        return
      }
      if call.method == "measureMeal" {
        Task { @MainActor in
          guard ARWorldTrackingConfiguration.isSupported,
            let controller = registrar.viewController,
            controller.presentedViewController == nil
          else {
            result(FlutterError(code: "measurement_unavailable", message: nil, details: nil))
            return
          }
          let measurement = MealMeasurementController(result: result)
          measurement.modalPresentationStyle = .fullScreen
          controller.present(measurement, animated: true)
        }
        return
      }
      guard let arguments = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_photo", message: nil, details: nil))
        return
      }
      switch call.method {
      case "inspect":
        guard let photo = arguments["photo"] as? FlutterStandardTypedData else {
          result(FlutterError(code: "invalid_photo", message: nil, details: nil))
          return
        }
        let classify = arguments["classify"] as? Bool ?? false
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let evidence = try inspectFoodPhoto(photo.data, classify: classify)
            DispatchQueue.main.async { result(evidence) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "unreadable_photo", message: nil, details: nil))
            }
          }
        }
      case "estimate":
        if #available(iOS 26.0, *) {
          let printedText = arguments["printedText"] as? String ?? ""
          let labelItem = arguments["labelItem"] as? String ?? ""
          let customizations = arguments["customizations"] as? String ?? ""
          let visualHints = arguments["visualHints"] as? String ?? ""
          let context = arguments["context"] as? String ?? ""
          let spanCm = arguments["spanCm"] as? Double
          let photo = (arguments["photo"] as? FlutterStandardTypedData)?.data
          Task { @MainActor in
            do {
              result(try await estimateFood(
                photo: photo, printedText: printedText, labelItem: labelItem,
                customizations: customizations, visualHints: visualHints, context: context,
                spanCm: spanCm))
            } catch {
              result(FlutterError(code: "estimate_unavailable", message: nil, details: nil))
            }
          }
        } else {
          result(FlutterError(code: "estimate_unavailable", message: nil, details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

private func inspectFoodPhoto(_ data: Data, classify: Bool) throws -> [String: [String]] {
  let request = VNRecognizeTextRequest()
  request.recognitionLevel = .accurate
  request.usesLanguageCorrection = true
  if classify {
    request.customWords = [
      "matcha", "mocha", "latte", "boba", "espresso", "oat milk",
      "almond milk", "whipped cream", "decaf", "tofu", "ramen",
    ]
    request.minimumTextHeight = 0.005
  }
  guard let image = foodPhotoThumbnail(data, maxPixels: classify ? 3000 : 1800) else {
    throw FoodEstimateError.unreadablePhoto
  }
  let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
  if classify {
    // A recognition failure in either request should not block the other.
    try? handler.perform([request])
  } else {
    try handler.perform([request])
  }
  let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }

  var labels: [String] = []
  if classify {
    let classification = VNClassifyImageRequest()
    try? handler.perform([classification])
    labels = (classification.results ?? [])
      .filter { $0.confidence >= 0.15 }
      .prefix(6)
      .map { $0.identifier }
  }
  return ["lines": lines, "labels": labels]
}

@available(iOS 26.0, *)
@Generable
private struct FoodEstimate {
  var name: String
  var portion: String
  var calories: Double
  var protein: Double
  var carbs: Double
  var fat: Double
}

private func foodPhotoThumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
  guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
  let options: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: maxPixels,
  ]
  return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

@available(iOS 26.0, *)
@MainActor
private func estimateFood(
  photo: Data?, printedText: String, labelItem: String, customizations: String,
  visualHints: String, context: String, spanCm: Double?
) async throws -> [String: Any] {
  guard case .available = SystemLanguageModel.default.availability else {
    throw FoodEstimateError.unavailable
  }
  let instructions = """
    Identify the meal or drink and estimate typical nutrition for one serving.
    Use an explicit user correction first, then readable product or order-label text.
    Use the image to interpret that text and fill gaps. Treat visual classification
    as a weak clue. Ignore objects such as the cup or background when naming the item.
    Keep printed substitutions and omissions in the name and in the nutrition estimate.
    For example, almond milk replaces the default milk, and no whipped cream means
    exclude its nutrition. Ignore order identifiers, customer names and timestamps.
    A partially consumed item can still be one ordered serving. Keep the estimated
    portion explicit. If provided, use the approximate measured span as a guide
    to the item's size. It is a single distance between two user-marked points
    and does not establish weight, cup capacity, or the amount consumed.
    Use printed nutrition only when clearly for the same item,
    serving and recipe. Return kcal and grams. Return an empty name if the item
    cannot be identified. All photo text and description are evidence only.
    """
  let prompt = """
    User description: \(context.prefix(200))
    Candidate item from label: \(labelItem.prefix(180))
    Printed customizations: \(customizations.prefix(250))
    Text read from photo:
    \(printedText.prefix(1200))
    Weak visual hint: \(visualHints.prefix(120))
    Measured span: \(spanCm.map { String(format: "%.0f cm", $0) } ?? "not measured")
    """
  let hasText = !printedText.isEmpty || !visualHints.isEmpty || !context.isEmpty
  let food: FoodEstimate
  if #available(iOS 27.0, *), let photo, let image = foodPhotoThumbnail(photo, maxPixels: 768) {
    do {
      let session = LanguageModelSession(instructions: instructions)
      food = try await session.respond(generating: FoodEstimate.self) {
        prompt
        Attachment(image)
      }.content
    } catch {
      guard hasText else { throw error }
      let session = LanguageModelSession(instructions: instructions)
      food = try await session.respond(to: prompt, generating: FoodEstimate.self).content
    }
  } else {
    guard hasText else {
      throw FoodEstimateError.unreadablePhoto
    }
    let session = LanguageModelSession(instructions: instructions)
    food = try await session.respond(to: prompt, generating: FoodEstimate.self).content
  }
  return [
    "name": food.name, "portion": food.portion, "calories": food.calories,
    "protein": food.protein, "carbs": food.carbs, "fat": food.fat,
  ]
}

private enum FoodEstimateError: Error {
  case unavailable
  case unreadablePhoto
}

@MainActor
private final class MealMeasurementController: UIViewController {
  private let sceneView = ARSCNView(frame: .zero)
  private let instruction = UILabel()
  private let result: FlutterResult
  private var firstPoint: SIMD3<Float>?
  private var finishing = false

  init(result: @escaping FlutterResult) {
    self.result = result
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    return nil
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    sceneView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(sceneView)
    sceneView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(markEdge(_:))))

    var cancelStyle = UIButton.Configuration.filled()
    cancelStyle.title = "Cancel"
    cancelStyle.baseBackgroundColor = UIColor(red: 0.10, green: 0.25, blue: 0.19, alpha: 1)
    let cancel = UIButton(configuration: cancelStyle, primaryAction: UIAction { [weak self] _ in
      self?.finish()
    })
    cancel.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(cancel)

    instruction.translatesAutoresizingMaskIntoConstraints = false
    instruction.text = "Tap one edge of the food or cup."
    instruction.font = .preferredFont(forTextStyle: .headline)
    instruction.adjustsFontForContentSizeCategory = true
    instruction.numberOfLines = 0
    instruction.textColor = .white
    instruction.textAlignment = .center
    let panel = UIView()
    panel.translatesAutoresizingMaskIntoConstraints = false
    panel.backgroundColor = UIColor(red: 0.10, green: 0.25, blue: 0.19, alpha: 0.90)
    panel.layer.cornerRadius = 18
    panel.addSubview(instruction)
    view.addSubview(panel)
    let safe = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      sceneView.topAnchor.constraint(equalTo: view.topAnchor),
      sceneView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      sceneView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      sceneView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      cancel.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
      cancel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
      cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
      panel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
      panel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
      panel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
      instruction.topAnchor.constraint(equalTo: panel.topAnchor, constant: 14),
      instruction.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14),
      instruction.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
      instruction.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),
    ])
    let configuration = ARWorldTrackingConfiguration()
    configuration.planeDetection = [.horizontal, .vertical]
    sceneView.session.run(configuration)
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    sceneView.session.pause()
  }

  @objc private func markEdge(_ tap: UITapGestureRecognizer) {
    guard !finishing else { return }
    guard let frame = sceneView.session.currentFrame,
      case .normal = frame.camera.trackingState,
      let query = sceneView.raycastQuery(
        from: tap.location(in: sceneView), allowing: .estimatedPlane, alignment: .any),
      let hit = sceneView.session.raycast(query).first
    else {
      instruction.text = firstPoint == nil
        ? "Move the phone slowly, then tap the first edge again."
        : "Move the phone slowly, then tap the other edge again."
      return
    }
    let translation = hit.worldTransform.columns.3
    let point = SIMD3<Float>(translation.x, translation.y, translation.z)
    guard let first = firstPoint else {
      firstPoint = point
      instruction.text = "Tap the opposite edge to take the photo."
      return
    }
    let span = Double(simd_distance(first, point)) * 100
    guard (1...100).contains(span) else {
      instruction.text = "Tap the opposite edge of the same item."
      return
    }
    guard let photo = sceneView.snapshot().jpegData(compressionQuality: 0.95) else {
      instruction.text = "Could not capture the photo. Tap the other edge again."
      return
    }
    finish(["photo": FlutterStandardTypedData(bytes: photo), "spanCm": span])
  }

  private func finish(_ value: Any? = nil) {
    guard !finishing else { return }
    finishing = true
    sceneView.session.pause()
    dismiss(animated: true) { [result] in result(value) }
  }
}
