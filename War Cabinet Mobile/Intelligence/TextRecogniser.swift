import Foundation
import Vision
import CoreGraphics
import UIKit

// MARK: - Recognised text

/// One piece of text found in a frame, with where it was.
struct RecognisedText: Hashable {
    var text: String
    /// Normalised bounding box, origin bottom-left, as Vision reports it.
    var boundingBox: CGRect
    var confidence: Double
}

// MARK: - OCR

/// On-device text recognition.
///
/// Apple's Vision framework runs entirely on the phone: no image leaves the
/// device, no API key, no per-frame cost. It is the reason this app can work
/// with the phone in aeroplane mode.
enum TextRecogniser {

    /// Recognises text in an image.
    ///
    /// `.accurate` is used rather than `.fast` because the panels being read are
    /// dense and small — a misread digit is worse than a slow frame.
    static func recognise(in image: CGImage) async throws -> [RecognisedText] {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let results: [RecognisedText] = observations.compactMap { observation in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    return RecognisedText(
                        text: candidate.string,
                        boundingBox: observation.boundingBox,
                        confidence: Double(candidate.confidence)
                    )
                }
                continuation.resume(returning: results)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            // Game text is a mix of names, digits and abbreviations; language
            // correction would "fix" unit names into ordinary words.
            request.recognitionLanguages = ["en-US"]

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Recognises text in image data, downscaling first if it is large.
    ///
    /// The iPhone 11 produces 828×1792 screenshots. Vision handles those
    /// comfortably, but a full-resolution photo of a screen does not need to be
    /// processed at full size to be read.
    static func recognise(in data: Data, maxDimension: CGFloat = 2400) async throws -> [RecognisedText] {
        guard let image = UIImage(data: data) else {
            throw IntelligenceError.unreadableImage
        }
        let scaled = image.downscaled(maxDimension: maxDimension)
        guard let cgImage = scaled.cgImage else {
            throw IntelligenceError.unreadableImage
        }
        return try await recognise(in: cgImage)
    }
}

// MARK: - Downscaling

extension UIImage {
    /// Returns a copy no larger than `maxDimension` on its longest side.
    func downscaled(maxDimension: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return self }
        let scale = maxDimension / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

// MARK: - Errors

enum IntelligenceError: LocalizedError {
    case unreadableImage
    case noTextFound
    case panelNotRecognised

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "That image could not be opened."
        case .noTextFound:
            return "No text was found in that image. It may not be a game screenshot, or the text may be too small."
        case .panelNotRecognised:
            return "The screen could not be identified, so nothing was recorded from it. Nothing is guessed when a panel is not recognised."
        }
    }
}
