import Foundation
import CoreGraphics

/// The wire format between the broadcast extension and the host app.
///
/// The extension runs in its own process under a hard 50 MB memory ceiling and
/// shares only an App Group container and a Darwin notification with the host.
/// Every record is one small JSON object per line — recognised text only, never
/// an image — so the file stays small and the extension never holds a frame in
/// memory.
///
/// This file exists in both the app target and the broadcast extension target
/// and must stay identical in both.
enum LiveCaptureWire {

    /// The shared App Group both targets are entitled to.
    static let appGroup = "group.com.organizationName.War-Cabinet-Mobile.shared"

    /// The capture extension's bundle identifier, which the broadcast picker
    /// needs to know which extension to offer.
    static let extensionBundleIdentifier = "com.organizationName.War-Cabinet-Mobile.warcabinetcapture"

    /// The Darwin notification posted after every append to the records file.
    static let notification = "com.organizationName.War-Cabinet-Mobile.livecapture"

    /// Folder inside the shared container.
    static let directoryName = "LiveCapture"
    static let recordsName = "records.jsonl"
    static let stopRequestName = "stop"
    static let armName = "arm.json"

    /// The most frames read in one broadcast. Past this the extension drops
    /// frames rather than letting the file grow without bound.
    static let maximumFrames = 600

    /// The largest the records file may grow to. Eight megabytes — a sixth of
    /// the ceiling — leaves the rest to Vision.
    static let maximumBytes = 8 * 1024 * 1024

    /// The longest side of a frame handed to Vision.
    static let maximumDimension = 1280

    /// The fewest seconds between two frames handed to Vision. ReplayKit sends
    /// far more frames than a game screen changes.
    static let minimumInterval: TimeInterval = 1.0

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    static func directoryURL(in container: URL? = nil) -> URL? {
        (container ?? containerURL)?.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func recordsURL(in container: URL? = nil) -> URL? {
        directoryURL(in: container)?.appendingPathComponent(recordsName)
    }

    static func stopRequestURL(in container: URL? = nil) -> URL? {
        directoryURL(in: container)?.appendingPathComponent(stopRequestName)
    }

    static func armURL(in container: URL? = nil) -> URL? {
        directoryURL(in: container)?.appendingPathComponent(armName)
    }
}

/// One line of recognised text, compactly, as Vision reported it.
struct LiveCaptureLine: Codable, Hashable {
    /// The text exactly as Vision read it.
    var t: String
    /// Normalised bounding box, origin bottom-left, as Vision reports it.
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    /// Vision's confidence in the reading, 0...1.
    var c: Double
}

/// One record appended by the broadcast extension.
struct LiveCaptureRecord: Codable, Hashable {
    enum Kind: String, Codable {
        case started
        case frame
        case ended
    }

    var kind: Kind

    /// Seconds since 1970 when the record was written.
    var at: Double

    /// Present on `frame` records only: the text read from that frame.
    var lines: [LiveCaptureLine]?

    /// Present on `started` records only: the seconds after which the
    /// extension ends the broadcast itself.
    var timeout: Int?

    /// Present on `ended` records only: why the broadcast ended.
    var reason: String?
}

/// The settings the host writes into the container when it arms a live
/// capture, so the extension knows how long this broadcast may run.
struct LiveCaptureArm: Codable, Hashable {
    /// Seconds the broadcast may run before the extension ends it itself.
    var timeoutSeconds: Int
    /// Seconds since 1970 when the host armed it.
    var armedAt: Double
}

/// Encodes and decodes records on disk, one JSON object per line.
enum LiveCaptureCoding {
    static func line(_ record: LiveCaptureRecord) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(record) else { return nil }
        data.append(0x0A)
        return data
    }

    static func record(_ line: Data) -> LiveCaptureRecord? {
        try? JSONDecoder().decode(LiveCaptureRecord.self, from: line)
    }
}
