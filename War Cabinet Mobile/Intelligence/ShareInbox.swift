import Foundation

/// The wire format between the share extension and the host app.
///
/// The extension runs in its own process and shares only an App Group
/// container with the app: the app publishes the round it has open there, and
/// the extension drops the shared screenshots beside it. The extension only
/// writes; the app only reads, removes and processes.
///
/// The format is duplicated in "War Cabinet Import/ShareViewController.swift"
/// and the two copies must stay identical.
enum ShareWire {

    /// The shared App Group both targets are entitled to.
    static let appGroup = "group.com.organizationName.War-Cabinet-Mobile.shared"

    /// Folder inside the shared container.
    static let directoryName = "ShareInbox"
    static let activeName = "active.json"
    static let pendingName = "pending"
    static let metaName = "share.json"
    static let imagePrefix = "image-"

    /// The most screenshots one share accepts, matching the in-app picker.
    static let maximumImages = 30

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    static func directoryURL(in container: URL? = nil) -> URL? {
        (container ?? containerURL)?.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func activeURL(in container: URL? = nil) -> URL? {
        directoryURL(in: container)?.appendingPathComponent(activeName)
    }

    static func pendingURL(in container: URL? = nil) -> URL? {
        directoryURL(in: container)?.appendingPathComponent(pendingName, isDirectory: true)
    }
}

/// The round the app has open, as the extension is told.
struct SharedRound: Codable, Hashable {
    var id: UUID
    var name: String
    /// The doctrine by name, as `Doctrine.rawValue`.
    var doctrine: String
    var updatedAt: Double

    var asDoctrine: Doctrine { Doctrine(rawValue: doctrine) ?? .allies }
}

/// One share: the screenshots a player handed over for a round.
///
/// It is what the extension writes once the player taps Import. Nothing is
/// recorded by the extension itself: the app reads the images with the same
/// collection session as its in-app picker.
struct SharedCapture: Codable, Hashable, Identifiable {
    var id: UUID
    /// The round it was shared into.
    var campaignID: UUID
    var campaignName: String
    var doctrine: String
    var addedAt: Double
    /// The shared image files, by name, inside the share's folder.
    var images: [String]
}

/// The app's side of the share extension's hand-in.
///
/// The app publishes the open round for the extension to show, and later
/// reads, processes and removes what the extension handed over.
struct ShareInbox {

    let container: URL?

    init(container: URL? = ShareWire.containerURL) {
        self.container = container
    }

    // MARK: Active round

    /// Tells the extension which round the app has open, so it can show the
    /// player which round a screenshot will be imported into.
    func publish(round id: UUID, name: String, doctrine: Doctrine) {
        guard let directory = ShareWire.directoryURL(in: container) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let shared = SharedRound(
            id: id,
            name: name,
            doctrine: doctrine.rawValue,
            updatedAt: Date().timeIntervalSince1970
        )
        guard let data = try? JSONEncoder().encode(shared),
              let url = ShareWire.activeURL(in: container) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Tells the extension that no round is open.
    func clearActive() {
        guard let url = ShareWire.activeURL(in: container) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Handed-over captures

    /// The captures the extension has handed over, oldest first.
    func pending() -> [SharedCapture] {
        guard let directory = ShareWire.pendingURL(in: container),
              let folders = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
              ) else {
            return []
        }

        var captures: [SharedCapture] = []
        for folder in folders {
            let meta = folder.appendingPathComponent(ShareWire.metaName)
            guard let data = try? Data(contentsOf: meta),
                  let capture = try? JSONDecoder().decode(SharedCapture.self, from: data) else { continue }
            captures.append(capture)
        }
        return captures.sorted { $0.addedAt < $1.addedAt }
    }

    /// The image data of one of a capture's files.
    func imageData(named name: String, in capture: SharedCapture) -> Data? {
        guard let folder = folderURL(for: capture) else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(name))
    }

    /// Removes a capture once it has been applied.
    func remove(_ id: UUID) {
        guard let directory = ShareWire.pendingURL(in: container) else { return }
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(id.uuidString, isDirectory: true)
        )
    }

    private func folderURL(for capture: SharedCapture) -> URL? {
        guard let directory = ShareWire.pendingURL(in: container) else { return nil }
        return directory.appendingPathComponent(capture.id.uuidString, isDirectory: true)
    }
}
