import CoreGraphics

// The verification harness compiles the engine for macOS, where UIKit is not
// available. `TextRecogniser.swift` declares `RecognisedText` but depends on
// UIKit and Vision, so the harness takes this copy of the declaration instead.
// It must stay identical to the one in the app target.

struct RecognisedText: Hashable {
    var text: String
    /// Normalised bounding box, origin bottom-left, as Vision reports it.
    var boundingBox: CGRect
    var confidence: Double
}
