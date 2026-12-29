import Foundation
import UIKit
import Vision

enum VisionOCR {
  static func recognizeText(in image: UIImage) async throws -> String {
    guard let cgImage = image.cgImage else {
      throw OCRError.badImage
    }
    // Vision's perform() is synchronous and heavy — never run on the main thread
    // or the Match / Share UI freezes ("not responsive").
    return try await withCheckedThrowingContinuation { cont in
      DispatchQueue.global(qos: .userInitiated).async {
        let request = VNRecognizeTextRequest { request, error in
          if let error {
            cont.resume(throwing: error)
            return
          }
          let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
          let lines = observations.compactMap { $0.topCandidates(1).first?.string }
          cont.resume(returning: lines.joined(separator: "\n"))
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US", "zh-Hant", "zh-Hans"]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
          try handler.perform([request])
        } catch {
          cont.resume(throwing: error)
        }
      }
    }
  }

  enum OCRError: LocalizedError {
    case badImage
    var errorDescription: String? { "Could not read image for OCR" }
  }
}
