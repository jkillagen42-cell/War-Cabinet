import Foundation
import CoreGraphics

// MARK: - Panel kinds

/// The distinct screens the app knows how to read.
///
/// Classification comes first and extraction second, exactly as the desktop
/// implementation learned to do it: reading a resource bar with the army-panel
/// extractor produces confident nonsense, so the app refuses to try.
enum PanelKind: String, CaseIterable, Identifiable {
    case resourceBar = "Resource Bar"
    case province = "Province"
    case armyComposition = "Army Composition"
    case armyInfo = "Army Info"
    case productionQueue = "Production Queue"
    case constructionQueue = "Construction Queue"
    case researchTree = "Research"
    case diplomacy = "Diplomacy"
    case espionageReport = "Espionage Report"
    case market = "Market"
    case mainMap = "Map"
    case unknown = "Unrecognised"

    var id: String { rawValue }

    /// What the player must have open for this panel to be readable.
    var captureHint: String {
        switch self {
        case .resourceBar: return "The main map, with the resource bar visible at the top."
        case .province: return "A province selected, with its panel open."
        case .armyComposition: return "An army selected, with its unit list showing."
        case .armyInfo: return "An army selected, then the info button for its combat values."
        case .productionQueue: return "A city's build menu, with the production queue showing."
        case .constructionQueue: return "A city's buildings panel."
        case .researchTree: return "The research panel, with a category open."
        case .diplomacy: return "The diplomacy list from the More menu."
        case .espionageReport: return "The espionage Reports tab."
        case .market: return "The stock market."
        case .mainMap: return "The map, zoomed out enough to see army markers."
        case .unknown: return "Any game screen."
        }
    }
}

// MARK: - Classification

/// Decides which game panel a frame shows, from its text alone.
///
/// The classifier is deterministic and rule-based on purpose. It is fast, it is
/// auditable, and — most importantly — it can decline: a frame that matches
/// nothing is returned as `.unknown` rather than being forced into the nearest
/// category and mined for false records.
enum PanelClassifier {

    /// Distinctive words per panel, weighted by how strongly they indicate it.
    private static let signatures: [PanelKind: [(term: String, weight: Double)]] = [
        .resourceBar: [
            ("food", 1.0), ("goods", 1.0), ("metal", 1.0), ("oil", 1.0),
            ("rare materials", 1.4), ("manpower", 1.2), ("money", 0.8),
        ],
        .province: [
            ("morale", 1.6), ("province", 1.2), ("victory points", 1.4),
            ("buildings", 1.0), ("resources", 0.6),
        ],
        .armyComposition: [
            ("units", 1.0), ("split army", 1.8), ("merge", 1.0),
            ("move", 0.6), ("attack", 0.6), ("hitpoints", 1.2),
        ],
        .armyInfo: [
            ("damage potential", 2.2), ("damage efficiency", 2.2),
            ("protection", 1.4), ("armor class", 1.8), ("vs unarmored", 1.6),
            ("vs heavy armor", 1.6), ("vs light armor", 1.6),
        ],
        .productionQueue: [
            ("production", 1.4), ("queue", 1.2), ("build", 0.8),
            ("remaining", 0.8), ("barracks", 1.2), ("tank plant", 1.4),
            ("aircraft factory", 1.4), ("ordnance foundry", 1.4), ("naval base", 1.4),
        ],
        .constructionQueue: [
            ("construction", 1.6), ("upgrade", 1.2), ("industry", 1.4),
            ("infrastructure", 1.2), ("fortification", 1.4), ("bunker", 1.4),
        ],
        .researchTree: [
            ("research", 1.8), ("technology", 1.2), ("blueprint", 1.4),
            ("elite", 1.0), ("day of availability", 1.8),
        ],
        .diplomacy: [
            ("diplomacy", 1.8), ("coalition", 1.6), ("right of way", 1.8),
            ("shared map", 1.6), ("shared intelligence", 1.8), ("war", 0.8),
            ("peace", 0.8), ("alliance", 1.2),
        ],
        .espionageReport: [
            ("espionage", 1.8), ("spy", 1.4), ("spies", 1.4),
            ("agents", 1.2), ("report", 0.8), ("reveal", 1.0),
        ],
        .market: [
            ("market", 1.6), ("offer", 1.2), ("sell", 1.0), ("buy", 1.0),
            ("price", 1.0), ("trades", 1.0),
        ],
        .mainMap: [
            ("day", 0.6), ("map", 1.0), ("provinces", 0.8),
        ],
    ]

    /// The minimum score a panel needs before it is accepted. Below this the
    /// frame is reported as unrecognised.
    private static let acceptanceThreshold: Double = 2.0

    struct Classification {
        var kind: PanelKind
        var score: Double
        var runnerUp: PanelKind?
        var runnerUpScore: Double?

        /// True when the winner is not clearly ahead of the runner-up, which is
        /// worth telling the player because it means the read may be wrong.
        var isAmbiguous: Bool {
            guard let runnerUpScore else { return false }
            return score - runnerUpScore < 1.0
        }
    }

    static func classify(_ text: [RecognisedText]) -> Classification {
        let haystack = text.map { $0.text.lowercased() }.joined(separator: " ")

        var scores: [(PanelKind, Double)] = []
        for (kind, terms) in signatures {
            var score = 0.0
            for (term, weight) in terms where haystack.contains(term) {
                score += weight
            }
            scores.append((kind, score))
        }

        scores.sort { $0.1 > $1.1 }
        let best = scores[0]
        let second: (PanelKind, Double)? = scores.count > 1 ? scores[1] : nil

        guard best.1 >= acceptanceThreshold else {
            return Classification(kind: .unknown, score: best.1, runnerUp: second?.0, runnerUpScore: second?.1)
        }

        return Classification(
            kind: best.0,
            score: best.1,
            runnerUp: second?.0,
            runnerUpScore: second?.1
        )
    }
}

// MARK: - Frame fingerprint

/// A 64-bit difference hash of a frame, used to skip duplicates.
///
/// The desktop implementation's most valuable lesson was that reprocessing the
/// same frame is pure waste; skipping it cut its frame time from 65 seconds to
/// 16. The same idea applies here, and it also stops one screenshot being
/// recorded as a dozen identical observations.
struct FrameFingerprint: Hashable {

    let value: UInt64

    /// Builds a fingerprint from an already-computed hash, for tests and for
    /// replaying a recorded frame.
    init(value: UInt64) {
        self.value = value
    }

    /// Computes a dHash: downscale to 9×8 greyscale, then record whether each
    /// pixel is brighter than its right-hand neighbour.
    init?(image: CGImage) {
        let width = 9
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)

        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var hash: UInt64 = 0
        for row in 0..<height {
            for column in 0..<(width - 1) {
                let left = pixels[row * width + column]
                let right = pixels[row * width + column + 1]
                hash <<= 1
                if left > right { hash |= 1 }
            }
        }
        value = hash
    }

    /// Hamming distance. Two frames within a small distance are the same screen.
    func distance(to other: FrameFingerprint) -> Int {
        (value ^ other.value).nonzeroBitCount
    }

    /// Whether two frames are close enough to be the same screen.
    func isSameScreen(as other: FrameFingerprint, tolerance: Int = 4) -> Bool {
        distance(to: other) <= tolerance
    }
}

/// Tracks fingerprints already seen in a session.
struct FingerprintCache {
    private var seen: [FrameFingerprint] = []
    private let capacity: Int

    init(capacity: Int = 64) {
        self.capacity = capacity
    }

    /// Returns true when this frame is new and should be processed.
    mutating func shouldProcess(_ fingerprint: FrameFingerprint) -> Bool {
        for existing in seen where existing.isSameScreen(as: fingerprint) {
            return false
        }
        seen.append(fingerprint)
        if seen.count > capacity {
            seen.removeFirst(seen.count - capacity)
        }
        return true
    }

    mutating func reset() {
        seen.removeAll()
    }
}
