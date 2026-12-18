import ReplayKit
import Vision
import CoreImage
import CoreGraphics
import Foundation

// MARK: - Wire format

// The wire format between the broadcast extension and the host app.
//
// The extension runs in its own process under a hard 50 MB memory ceiling and
// shares only an App Group container and a Darwin notification with the host.
// Every record is one small JSON object per line — recognised text only, never
// an image — so the file stays small and no frame is ever held in memory.
//
// The extension target takes its files individually, so these declarations live
// here; the host's copy is in "War Cabinet Mobile/Intelligence/
// LiveCaptureWire.swift" and the two must stay identical.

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

// MARK: - Broadcast handler

/// The ReplayKit Broadcast Upload Extension.
///
/// It runs in its own process under a hard 50 MB memory ceiling. Each frame is
/// downsampled immediately, its text is read with Vision, and only the text —
/// compact, never an image — is appended to the shared App Group container.
/// The host app is told by Darwin notification and does the classification
/// and extraction.
///
/// The player starts the broadcast (from Control Centre or the picker) and
/// stops it from Control Centre, or with the Collection screen's stop button,
/// which writes a stop request here. The broadcast also ends itself at the
/// timeout the host armed: 600 seconds without one.
class SampleHandler: RPBroadcastSampleHandler {

    private let fileManager = FileManager.default
    private let queue = DispatchQueue(label: "warcabinet.capture.ocr", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private var container: URL?
    private var recordsURL: URL?
    private var stopURL: URL?
    private var handle: FileHandle?
    private var frames = 0
    private var timeoutSeconds = 600
    private var lastFrameAt = Date.distantPast
    private var isReading = false
    private var stopped = false
    private var endReason: String?

    // MARK: Broadcast lifecycle

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        container = LiveCaptureWire.containerURL
        guard let directory = LiveCaptureWire.directoryURL(in: container) else {
            endBroadcast(reason: "The shared container is unavailable, so nothing can be captured.")
            return
        }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        recordsURL = LiveCaptureWire.recordsURL(in: container)
        stopURL = LiveCaptureWire.stopRequestURL(in: container)

        // The host's arming carries the timeout; without one the broadcast
        // runs ten minutes. Never indefinitely: a broadcast nobody is watching
        // is not what the player authorised.
        if let armURL = LiveCaptureWire.armURL(in: container),
           let data = try? Data(contentsOf: armURL),
           let arm = try? JSONDecoder().decode(LiveCaptureArm.self, from: data),
           arm.timeoutSeconds >= 30 {
            timeoutSeconds = min(arm.timeoutSeconds, 3600)
        } else {
            timeoutSeconds = 600
        }

        stopped = false
        endReason = nil
        frames = 0
        isReading = false
        lastFrameAt = .distantPast

        // The extension owns the records file: a new broadcast starts it
        // afresh.
        guard let recordsURL else { return }
        fileManager.createFile(atPath: recordsURL.path, contents: nil)
        handle = try? FileHandle(forWritingTo: recordsURL)
        write(LiveCaptureRecord(kind: .started, at: Date().timeIntervalSince1970, timeout: timeoutSeconds))

        let limit = timeoutSeconds
        DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(limit)) { [weak self] in
            self?.endBroadcast(reason: "Live capture timed out after \(limit) seconds.")
        }
    }

    override func broadcastPaused() {
    }

    override func broadcastResumed() {
    }

    override func broadcastFinished() {
        // The end record is written even when the broadcast ended by itself:
        // it is what tells the host the recording has stopped.
        let record = LiveCaptureRecord(
            kind: .ended,
            at: Date().timeIntervalSince1970,
            reason: endReason ?? "Stopped from Control Centre."
        )
        if let handle, let data = LiveCaptureCoding.line(record) {
            try? handle.write(contentsOf: data)
            notifyHost()
        }
        try? handle?.close()
        handle = nil
        if let stopURL { try? fileManager.removeItem(at: stopURL) }
    }

    // MARK: Frames

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, !stopped else { return }

        let now = Date()
        // ReplayKit sends far more frames than a game screen changes, and OCR
        // is the expensive part of the 50 MB ceiling.
        guard now.timeIntervalSince(lastFrameAt) >= LiveCaptureWire.minimumInterval else { return }
        guard !isReading, frames < LiveCaptureWire.maximumFrames else { return }
        if let stopURL, fileManager.fileExists(atPath: stopURL.path) {
            endBroadcast(reason: "Stopped by the Supreme Commander.")
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        lastFrameAt = now
        isReading = true

        // Downsample straight away: the frame is copied once, at no more than
        // 1280 pixels on its longest side. Vision never needs more, and only
        // one frame is in flight at a time.
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent
        let longest = max(extent.width, extent.height)
        guard longest > 0 else {
            isReading = false
            return
        }
        let scale = min(1.0, CGFloat(LiveCaptureWire.maximumDimension) / longest)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else {
            isReading = false
            return
        }

        queue.async { [weak self] in
            guard let self else { return }
            autoreleasepool {
                let lines = self.recognise(cgImage)
                self.isReading = false
                guard !lines.isEmpty, !self.stopped else { return }
                self.frames += 1
                self.write(LiveCaptureRecord(
                    kind: .frame,
                    at: Date().timeIntervalSince1970,
                    lines: lines
                ))
                self.notifyHost()
            }
        }
    }

    // MARK: OCR

    /// Reads the text of one downsampled frame, exactly as Vision reports it:
    /// no language correction, so unit names are not "fixed" into other words.
    private func recognise(_ image: CGImage) -> [LiveCaptureLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        let observations = request.results ?? []
        return observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return LiveCaptureLine(
                t: candidate.string,
                x: Double(box.minX), y: Double(box.minY),
                w: Double(box.width), h: Double(box.height),
                c: Double(candidate.confidence)
            )
        }
    }

    // MARK: Records

    private func write(_ record: LiveCaptureRecord) {
        guard !stopped, let handle, let data = LiveCaptureCoding.line(record) else { return }

        // Past the byte budget the extension drops frames rather than letting
        // the file grow toward the ceiling.
        if record.kind != .started, let recordsURL,
           let attributes = try? fileManager.attributesOfItem(atPath: recordsURL.path),
           let size = attributes[.size] as? NSNumber,
           size.intValue + data.count > LiveCaptureWire.maximumBytes {
            return
        }
        try? handle.write(contentsOf: data)
    }

    private func notifyHost() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(LiveCaptureWire.notification as CFString),
            nil,
            nil,
            true
        )
    }

    private func endBroadcast(reason: String) {
        guard !stopped else { return }
        stopped = true
        endReason = reason
        finishBroadcastWithError(NSError(
            domain: "WarCabinetCapture",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: reason]
        ))
    }
}
