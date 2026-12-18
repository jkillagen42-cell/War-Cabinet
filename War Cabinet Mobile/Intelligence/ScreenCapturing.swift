import Foundation
import CoreGraphics
import Observation

// MARK: - Frames

/// One frame of recognised text, as a live capture source read it.
struct LiveCaptureFrame {
    var text: [RecognisedText]
    var at: Date
}

// MARK: - Seam

/// A source of live screen capture for a collection session.
///
/// The Collection screen and the session talk to this protocol, never to
/// ReplayKit directly, so ScreenCaptureKit can replace the live capture path
/// later without touching the session, the banner or the timeout.
protocol ScreenCapturing: AnyObject {
    /// Shown in the log and on the banner.
    var name: String { get }
    /// True while a broadcast is running: between its start record and its end.
    var isCapturing: Bool { get }
    /// Seconds left before the running broadcast's timeout.
    var secondsRemaining: Int { get }

    /// Called with every newly captured frame.
    var onFrame: ((LiveCaptureFrame) -> Void)? { get set }
    /// Called when a broadcast ends, with why.
    var onEnded: ((String) -> Void)? { get set }

    /// Records the timeout and starts watching the shared container.
    ///
    /// The broadcast itself is started by the player — from Control Centre or
    /// the system's broadcast picker. iOS gives no app a way to start another
    /// process's broadcast silently.
    func arm(timeout: TimeInterval)

    /// Asks the running broadcast to stop. iOS gives the host no direct way to
    /// end another process's broadcast, so the request goes through the shared
    /// container and the extension ends it.
    func stop()

    /// Re-reads the container; called when the Collection screen appears.
    func refresh()
}

extension LiveCaptureRecord {
    /// The text this record carries, as the classifier and extractor read it.
    var recognisedText: [RecognisedText] {
        (lines ?? []).map {
            RecognisedText(
                text: $0.t,
                boundingBox: CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h),
                confidence: $0.c
            )
        }
    }
}

// MARK: - ReplayKit

/// The ReplayKit broadcast, as seen from the host app.
///
/// The extension downsamples each frame, reads its text with Vision and
/// appends a compact record to the shared container, then posts a Darwin
/// notification. This reads only the records appended since the last read and
/// hands each frame on. It never sees the screen itself and never holds a
/// frame: only the extension does, for the moment it takes to read the text
/// out of it.
@Observable
final class ReplayKitCapture: ScreenCapturing {

    let name = "Live screen capture"

    private(set) var isCapturing = false

    @ObservationIgnored var onFrame: ((LiveCaptureFrame) -> Void)?
    @ObservationIgnored var onEnded: ((String) -> Void)?

    @ObservationIgnored private let container: URL?
    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private let readQueue = DispatchQueue(label: "warcabinet.live-capture.read")
    @ObservationIgnored private var offset: UInt64 = 0
    @ObservationIgnored private var broadcastStartedAt: Date?
    @ObservationIgnored private var broadcastTimeout: TimeInterval = 600
    @ObservationIgnored private var frames = 0
    @ObservationIgnored private var armed = false
    @ObservationIgnored private var watching = false

    init(container: URL? = LiveCaptureWire.containerURL) {
        self.container = container
    }

    deinit {
        stopWatching()
    }

    var secondsRemaining: Int {
        guard let broadcastStartedAt else { return 0 }
        return max(0, Int(broadcastTimeout - Date().timeIntervalSince(broadcastStartedAt)))
    }

    // MARK: Control

    func arm(timeout: TimeInterval) {
        guard let directory = LiveCaptureWire.directoryURL(in: container) else { return }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        // A fresh arming forgets the previous broadcast's records and stop
        // request, and reads only what is appended from now on. The extension
        // owns the records file and clears it when its broadcast starts.
        if let stop = LiveCaptureWire.stopRequestURL(in: container) {
            try? fileManager.removeItem(at: stop)
        }
        let arm = LiveCaptureArm(timeoutSeconds: Int(timeout), armedAt: Date().timeIntervalSince1970)
        if let url = LiveCaptureWire.armURL(in: container),
           let data = try? JSONEncoder().encode(arm) {
            try? data.write(to: url, options: .atomic)
        }

        let size = (try? fileManager.attributesOfItem(atPath: LiveCaptureWire.recordsURL(in: container)?.path ?? "")[.size] as? NSNumber)?.uint64Value ?? 0
        offset = size
        frames = 0
        isCapturing = false
        broadcastStartedAt = nil
        broadcastTimeout = timeout
        armed = true
        startWatching()
    }

    func stop() {
        guard armed, isCapturing else { return }
        if let url = LiveCaptureWire.stopRequestURL(in: container) {
            try? Data("stop".utf8).write(to: url, options: .atomic)
        }
    }

    func refresh() {
        if armed { startWatching() }
        readNewRecords()
    }

    /// Stops watching and forgets any broadcast; called when the collection
    /// session has ended.
    func disarm() {
        armed = false
        stopWatching()
        isCapturing = false
        broadcastStartedAt = nil
    }

    // MARK: Reading

    /// Reads the records appended since the last read and hands each on.
    /// Returns them as read, so the wire can be checked directly.
    @discardableResult
    func readNewRecords() -> [LiveCaptureRecord] {
        let records = readQueue.sync { readOnQueue() }
        if !records.isEmpty {
            apply(records)
        }
        return records
    }

    private func readOnQueue() -> [LiveCaptureRecord] {
        guard let url = LiveCaptureWire.recordsURL(in: container),
              let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }

        do {
            let size = try handle.seekToEnd()
            // The extension clears the records file when its broadcast starts,
            // so an offset past the end means a new file: read it from the top.
            if offset > size { offset = 0 }
            guard size > offset else { return [] }

            try handle.seek(toOffset: offset)
            let data = try handle.readToEnd() ?? Data()
            guard !data.isEmpty else { return [] }
            offset += UInt64(data.count)

            var records: [LiveCaptureRecord] = []
            for line in data.split(separator: 0x0A) {
                if let record = LiveCaptureCoding.record(Data(line)) {
                    records.append(record)
                }
            }
            return records
        } catch {
            return []
        }
    }

    /// Applies read records: updates the banner state and hands frames on.
    private func apply(_ records: [LiveCaptureRecord]) {
        for record in records {
            switch record.kind {
            case .started:
                isCapturing = true
                broadcastStartedAt = Date(timeIntervalSince1970: record.at)
                broadcastTimeout = TimeInterval(record.timeout ?? 600)
                frames = 0

            case .frame:
                guard isCapturing else { continue }
                frames += 1
                let text = record.recognisedText
                guard !text.isEmpty else { continue }
                onFrame?(LiveCaptureFrame(text: text, at: Date(timeIntervalSince1970: record.at)))

            case .ended:
                guard isCapturing else { continue }
                isCapturing = false
                broadcastStartedAt = nil
                stopWatching()
                armed = false
                onEnded?(record.reason ?? "The broadcast ended.")
            }
        }
    }

    // MARK: Darwin notifications

    private func startWatching() {
        guard !watching else { return }
        watching = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let capture = Unmanaged<ReplayKitCapture>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async {
                    capture.readNewRecords()
                }
            },
            LiveCaptureWire.notification as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func stopWatching() {
        guard watching else { return }
        watching = false
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(LiveCaptureWire.notification as CFString),
            nil
        )
    }
}
