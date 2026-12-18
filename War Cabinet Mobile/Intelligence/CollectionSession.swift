import Foundation
import UIKit
import Observation

/// One authorised intelligence collection session.
///
/// A session is explicit, visible and bounded: it starts when the player starts
/// it, shows a banner while it runs, and stops itself at the timeout. Nothing is
/// captured outside a session.
@Observable
final class CollectionSession {

    enum State: Equatable {
        case idle
        case running
        case finished
        case stopped
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var startedAt: Date?
    private(set) var framesRead = 0
    private(set) var framesSkipped = 0
    private(set) var framesUnreadable = 0
    private(set) var recordsCreated = 0
    private(set) var recordsUpdated = 0
    private(set) var log: [LogEntry] = []
    private(set) var secondsRemaining: Int = 0

    /// The hard ceiling on a session. A collection that runs unattended is not
    /// what the player authorised.
    let timeout: TimeInterval

    private var fingerprints = FingerprintCache()
    private var timeoutTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?

    struct LogEntry: Identifiable, Hashable {
        var id = UUID()
        var at: Date
        var message: String
        var status: OperationalStatus
    }

    init(timeout: TimeInterval = 600) {
        self.timeout = timeout
    }

    // MARK: Lifecycle

    func start() {
        guard state != .running else { return }
        state = .running
        startedAt = Date()
        secondsRemaining = Int(timeout)
        framesRead = 0
        framesSkipped = 0
        framesUnreadable = 0
        recordsCreated = 0
        recordsUpdated = 0
        log = []
        fingerprints.reset()
        append("Collection session started. Timeout \(Int(timeout / 60)) minutes.", status: .sound)

        timeoutTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.state == .running else { return }
                self.append("Session timed out and stopped itself.", status: .caution)
                self.stop(reason: "Timed out")
            }
        }

        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                await MainActor.run {
                    guard self.state == .running, let startedAt = self.startedAt else { return }
                    self.secondsRemaining = max(0, Int(self.timeout - Date().timeIntervalSince(startedAt)))
                }
            }
        }
    }

    func stop(reason: String = "Stopped by the Supreme Commander") {
        timeoutTask?.cancel()
        tickTask?.cancel()
        timeoutTask = nil
        tickTask = nil
        if state == .running {
            state = .stopped
            append("Session stopped: \(reason).", status: .caution)
        }
    }

    func fail(_ message: String) {
        timeoutTask?.cancel()
        tickTask?.cancel()
        state = .failed(message)
        append(message, status: .critical)
    }

    func finish() {
        timeoutTask?.cancel()
        tickTask?.cancel()
        if state == .running {
            state = .finished
            append("Session complete.", status: .sound)
        }
    }

    // MARK: Processing

    /// Processes one image: fingerprint, OCR, classify, extract.
    ///
    /// Returns nil when the frame was skipped as a duplicate, which is the normal
    /// case when the player imports several shots of the same screen.
    func process(imageData: Data, doctrine: Doctrine) async -> ExtractionResult? {
        guard state == .running else { return nil }

        guard let image = UIImage(data: imageData),
              let cgImage = image.cgImage else {
            framesUnreadable += 1
            append("An image could not be opened.", status: .critical)
            return nil
        }

        // Skip frames already seen this session.
        if let fingerprint = FrameFingerprint(image: cgImage),
           !fingerprints.shouldProcess(fingerprint) {
            framesSkipped += 1
            append("Skipped a duplicate frame.", status: .unknown)
            return nil
        }

        do {
            let text = try await TextRecogniser.recognise(in: cgImage)
            return extract(from: text, doctrine: doctrine)
        } catch {
            framesUnreadable += 1
            append(error.localizedDescription, status: .critical)
            return nil
        }
    }

    /// Processes one live frame: the broadcast extension has already read its
    /// text with Vision, so only classification and extraction remain — the
    /// same ones an imported screenshot goes through.
    func process(recognisedText text: [RecognisedText], doctrine: Doctrine) -> ExtractionResult? {
        guard state == .running else { return nil }
        return extract(from: text, doctrine: doctrine)
    }

    /// Classifies and extracts one frame of recognised text.
    private func extract(from text: [RecognisedText], doctrine: Doctrine) -> ExtractionResult? {
        guard !text.isEmpty else {
            framesUnreadable += 1
            append("No text found in a frame.", status: .caution)
            return nil
        }

        let classification = PanelClassifier.classify(text)
        guard classification.kind != .unknown else {
            framesUnreadable += 1
            append("Frame not recognised as a game panel. Nothing recorded.", status: .caution)
            return nil
        }

        let result = PanelExtractor.extract(
            from: text,
            panel: classification.kind,
            doctrine: doctrine
        )

        framesRead += 1

        if result.isEmpty {
            let reason = result.unreadableFields.first ?? "Nothing usable was found."
            append("\(classification.kind.rawValue): \(reason)", status: .caution)
            return nil
        }

        recordsCreated += result.recordCount
        append("\(classification.kind.rawValue): \(result.recordCount) record\(result.recordCount == 1 ? "" : "s").", status: .sound)

        if classification.isAmbiguous, let runnerUp = classification.runnerUp {
            append("Panel could be \(runnerUp.rawValue) rather than \(classification.kind.rawValue). Check the records before trusting them.", status: .caution)
        }

        return result
    }

    // MARK: Logging

    private func append(_ message: String, status: OperationalStatus) {
        log.append(LogEntry(at: Date(), message: message, status: status))
        if log.count > 200 {
            log.removeFirst(log.count - 200)
        }
    }

    var summary: CollectionRecord? {
        guard let startedAt else { return nil }
        return CollectionRecord(
            startedAt: startedAt,
            endedAt: Date(),
            framesRead: framesRead,
            framesUnreadable: framesUnreadable,
            recordsCreated: recordsCreated,
            recordsUpdated: recordsUpdated
        )
    }
}
