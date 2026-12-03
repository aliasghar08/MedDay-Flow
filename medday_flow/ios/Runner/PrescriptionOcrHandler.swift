import Flutter
import UIKit
import Vision

/// Native iOS on-device OCR handler using UIImagePickerController + Apple Vision.
final class PrescriptionOcrHandler: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {

  private var pendingResult: FlutterResult?
  private weak var presentingController: UIViewController?
  private let ocrQueue = DispatchQueue(label: "com.dartnexuslab.meddayflow.ocr", qos: .userInitiated)

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult, from viewController: UIViewController?) {
    switch call.method {
    case "scanFromCamera":
      presentPicker(sourceType: .camera, result: result, from: viewController)
    case "scanFromGallery":
      presentPicker(sourceType: .photoLibrary, result: result, from: viewController)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func presentPicker(
    sourceType: UIImagePickerController.SourceType,
    result: @escaping FlutterResult,
    from viewController: UIViewController?
  ) {
    guard pendingResult == nil else {
      result(FlutterError(code: "OCR_BUSY", message: "An OCR scan is already in progress.", details: nil))
      return
    }

    guard UIImagePickerController.isSourceTypeAvailable(sourceType) else {
      let label = sourceType == .camera ? "Camera" : "Photo Library"
      result(FlutterError(code: "SOURCE_UNAVAILABLE", message: "\(label) is unavailable on this device.", details: nil))
      return
    }

    guard let presenter = viewController ?? resolveTopViewController() else {
      result(FlutterError(code: "NO_PRESENTER", message: "Unable to present image picker.", details: nil))
      return
    }

    pendingResult = result
    presentingController = presenter

    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      let picker = UIImagePickerController()
      picker.sourceType = sourceType
      picker.delegate = self
      picker.allowsEditing = false
      presenter.present(picker, animated: true, completion: nil)
    }
  }

  private func resolveTopViewController() -> UIViewController? {
    guard let scene = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.activationState == .foregroundActive }),
      let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
    else {
      return UIApplication.shared.windows.first(where: { $0.isKeyWindow })?.rootViewController
    }

    var top = root
    while let presented = top.presentedViewController {
      top = presented
    }
    return top
  }

  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    let callback = pendingResult
    pendingResult = nil
    presentingController = nil
    picker.dismiss(animated: true) {
      callback?([String]())
    }
  }

  func imagePickerController(
    _ picker: UIImagePickerController,
    didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
  ) {
    let callback = pendingResult
    pendingResult = nil
    presentingController = nil

    guard let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage) else {
      picker.dismiss(animated: true) {
        callback?(FlutterError(code: "IMAGE_MISSING", message: "No image was returned from picker.", details: nil))
      }
      return
    }

    picker.dismiss(animated: true) { [weak self] in
      guard let self = self else {
        callback?([String]())
        return
      }
      self.recognizeText(in: image) { lines, error in
        DispatchQueue.main.async {
          if let error = error {
            callback?(FlutterError(code: "OCR_FAILED", message: error.localizedDescription, details: nil))
          } else {
            callback?(lines)
          }
        }
      }
    }
  }

  private func recognizeText(
    in image: UIImage,
    completion: @escaping ([String], Error?) -> Void
  ) {
    guard let cgImage = image.cgImage else {
      completion([], nil)
      return
    }

    let orientation = cgImageOrientation(from: image.imageOrientation)
    ocrQueue.async {
      let request = VNRecognizeTextRequest { request, error in
        if let error = error {
          completion([], error)
          return
        }
        guard let observations = request.results as? [VNRecognizedTextObservation] else {
          completion([], nil)
          return
        }
        let lines = observations.compactMap { observation -> String? in
          guard let candidate = observation.topCandidates(1).first else {
            return nil
          }
          let trimmed = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
          return trimmed.isEmpty ? nil : trimmed
        }
        completion(lines, nil)
      }
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true

      let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
      do {
        try handler.perform([request])
      } catch {
        completion([], error)
      }
    }
  }

  private func cgImageOrientation(from uiOrientation: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch uiOrientation {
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
}
