import UIKit
import SwiftUI
import Observation
import UniformTypeIdentifiers
import Foundation

// MARK: - Wire format

// The wire format between the share extension and the host app.
//
// The extension runs in its own process and shares only an App Group
// container with the app: the app publishes the round it has open there, and
// the extension drops the shared screenshots beside it. The extension only
// writes; the app only reads, removes and processes — the app is what runs
// the Vision OCR, classification, extraction and provenance path, through the
// same collection session as its in-app picker.
//
// The extension target takes its files individually, so these declarations
// live here; the app's copy is in "War Cabinet Mobile/Intelligence/
// ShareInbox.swift" and the two must stay identical.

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

    var doctrineName: String { doctrine }
}

/// One share: the screenshots a player handed over for a round.
struct SharedCapture: Codable, Hashable, Identifiable {
    var id: UUID
    var campaignID: UUID
    var campaignName: String
    var doctrine: String
    var addedAt: Double
    /// The shared image files, by name, inside the share's folder.
    var images: [String]
}

// MARK: - Palette

private enum ImportTheme {
    static let background = Color(hex: 0x0D1310)
    static let surface = Color(hex: 0x151E19)
    static let hairline = Color(hex: 0x2A3A31)
    static let ink = Color(hex: 0xE9EFE8)
    static let inkSecondary = Color(hex: 0x9DAE9F)
    static let inkTertiary = Color(hex: 0x6B7C6E)
    static let brass = Color(hex: 0xC9A24C)
    static let signalAmber = Color(hex: 0xD9A340)
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

// MARK: - Model

@Observable
private final class ImportModel {
    var round: SharedRound?
    var imageCount = 0
    var isReading = true
    var isImporting = false
    var failure: String?
}

// MARK: - View

private struct ImportView: View {
    var model: ImportModel
    var onImport: () -> Void
    var onCancel: () -> Void

    var body: some View {
        ZStack {
            ImportTheme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("WAR CABINET")
                        .font(.system(size: 11, weight: .bold))
                        .kerning(3)
                        .foregroundStyle(ImportTheme.brass)

                    if model.isReading {
                        HStack(spacing: 8) {
                            ProgressView().tint(ImportTheme.brass)
                            Text("Reading the shared screenshots…")
                                .font(.system(size: 13))
                                .foregroundStyle(ImportTheme.inkSecondary)
                        }
                    } else if let round = model.round {
                        roundPanel(round)
                    } else {
                        emptyPanel
                    }

                    if let failure = model.failure {
                        Text(failure)
                            .font(.system(size: 12))
                            .foregroundStyle(ImportTheme.signalAmber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func roundPanel(_ round: SharedRound) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.imageCount == 1
                     ? "Import 1 screenshot into"
                     : "Import \(model.imageCount) screenshots into")
                    .font(.system(size: 12))
                    .foregroundStyle(ImportTheme.inkSecondary)
                Text(round.name)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(ImportTheme.ink)
                Text("\(round.doctrineName) · the round open in War Cabinet")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(ImportTheme.inkTertiary)
            }

            Text("Each screenshot is read with the same Vision OCR, classification and extraction as the in-app picker, and merged into this round with its provenance kept. Nothing is recorded until you tap Import; Cancel leaves the round as it is.")
                .font(.system(size: 12))
                .foregroundStyle(ImportTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.imageCount == 0 {
                Text("No screenshots were shared. Nothing has been recorded.")
                    .font(.system(size: 12))
                    .foregroundStyle(ImportTheme.signalAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: onImport) {
                HStack(spacing: 8) {
                    if model.isImporting {
                        ProgressView().tint(ImportTheme.background).scaleEffect(0.8)
                    }
                    Text(model.imageCount == 1
                         ? "Import Screenshot"
                         : "Import \(model.imageCount) Screenshots")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(ImportTheme.background)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ImportTheme.brass))
            }
            .disabled(model.imageCount == 0 || model.isImporting)

            Button(action: onCancel) {
                Text("Cancel")
                    .font(.system(size: 15))
                    .foregroundStyle(ImportTheme.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ImportTheme.surface))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(ImportTheme.hairline, lineWidth: 1)
                    )
            }
            .disabled(model.isImporting)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ImportTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ImportTheme.hairline, lineWidth: 1)
        )
    }

    private var emptyPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No round is open in War Cabinet")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ImportTheme.ink)
            Text("Open War Cabinet, start the round you are playing, then share the screenshots again. Nothing has been recorded.")
                .font(.system(size: 12))
                .foregroundStyle(ImportTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onCancel) {
                Text("Close")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ImportTheme.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ImportTheme.surface))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(ImportTheme.hairline, lineWidth: 1)
                    )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ImportTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ImportTheme.hairline, lineWidth: 1)
        )
    }
}

// MARK: - Share view controller

/// The Photos share sheet's War Cabinet entry.
///
/// It shows which round the screenshot will be imported into and lets the
/// player cancel before anything is recorded. Nothing is recorded here: on
/// Import the images are dropped into the shared App Group for the app's
/// collection session to read with the same OCR, classification, extraction
/// and provenance path as its in-app picker.
@objc(ShareViewController)
final class ShareViewController: UIViewController {

    private let model = ImportModel()
    private var images: [Data] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(hex: 0x0D1310)
        let host = UIHostingController(rootView: ImportView(model: model, onImport: { [weak self] in
            self?.importTapped()
        }, onCancel: { [weak self] in
            self?.cancelTapped()
        }))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
        load()
    }

    // MARK: Loading

    private func load() {
        model.round = readRound()
        let providers = imageProviders()

        guard !providers.isEmpty else {
            images = []
            model.imageCount = 0
            model.isReading = false
            return
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var loaded: [Data] = []
        for provider in providers.prefix(ShareWire.maximumImages) {
            group.enter()
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                if let data {
                    lock.lock()
                    loaded.append(data)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.images = loaded
            self.model.imageCount = loaded.count
            self.model.isReading = false
        }
    }

    /// The images the player shared, from the share sheet's attachments.
    private func imageProviders() -> [NSItemProvider] {
        var providers: [NSItemProvider] = []
        for item in extensionContext?.inputItems ?? [] {
            guard let extensionItem = item as? NSExtensionItem else { continue }
            for attachment in extensionItem.attachments ?? [] {
                guard attachment.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { continue }
                providers.append(attachment)
            }
        }
        return providers
    }

    /// The round the app last published as open, which the screenshot will be
    /// imported into.
    private func readRound() -> SharedRound? {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ShareWire.appGroup
        ) else { return nil }
        let url = container
            .appendingPathComponent(ShareWire.directoryName, isDirectory: true)
            .appendingPathComponent(ShareWire.activeName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SharedRound.self, from: data)
    }

    // MARK: Actions

    private func importTapped() {
        guard !model.isImporting else { return }
        model.isImporting = true
        guard commit() else {
            model.failure = "The screenshots could not be handed to War Cabinet. Nothing has been recorded."
            model.isImporting = false
            return
        }
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    private func cancelTapped() {
        extensionContext?.cancelRequest(withError: NSError(
            domain: NSCocoaErrorDomain,
            code: NSUserCancelledError
        ))
    }

    /// Drops the shared images into the shared App Group for the app's
    /// collection session. Nothing is recorded in the round here.
    private func commit() -> Bool {
        guard let round = model.round, !images.isEmpty else { return false }
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ShareWire.appGroup
        ) else { return false }

        let directory = container
            .appendingPathComponent(ShareWire.directoryName, isDirectory: true)
            .appendingPathComponent(ShareWire.pendingName, isDirectory: true)
        let id = UUID()
        let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return false
        }

        var names: [String] = []
        for (index, image) in images.enumerated() {
            let name = "\(ShareWire.imagePrefix)\(index + 1)"
            do {
                try image.write(to: folder.appendingPathComponent(name), options: .atomic)
                names.append(name)
            } catch {
                continue
            }
        }
        guard !names.isEmpty else {
            try? FileManager.default.removeItem(at: folder)
            return false
        }

        let capture = SharedCapture(
            id: id,
            campaignID: round.id,
            campaignName: round.name,
            doctrine: round.doctrine,
            addedAt: Date().timeIntervalSince1970,
            images: names
        )
        do {
            let data = try JSONEncoder().encode(capture)
            try data.write(
                to: folder.appendingPathComponent(ShareWire.metaName),
                options: .atomic
            )
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return false
        }
        return true
    }
}
