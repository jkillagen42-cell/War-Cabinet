import Foundation

/// On-device persistence for campaigns, orders and settings.
///
/// Everything lives in Application Support as a single JSON document per
/// campaign. No network, no sync, no cloud: the player's campaign is their own,
/// and the app works with the phone in aeroplane mode.
actor CampaignStore {

    static let shared = CampaignStore()

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    // MARK: - Locations

    private var rootDirectory: URL {
        get throws {
            let base = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let directory = base.appendingPathComponent("WarCabinet", isDirectory: true)
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            return directory
        }
    }

    private func campaignsDirectory() throws -> URL {
        let directory = try rootDirectory.appendingPathComponent("Campaigns", isDirectory: true)
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    private func campaignURL(_ id: UUID) throws -> URL {
        try campaignsDirectory().appendingPathComponent("\(id.uuidString).json")
    }

    private func ordersURL(_ campaignID: UUID) throws -> URL {
        try campaignsDirectory().appendingPathComponent("\(campaignID.uuidString)-orders.json")
    }

    // MARK: - Campaigns

    func loadCampaigns() throws -> [Campaign] {
        let directory = try campaignsDirectory()
        let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.contains("-orders") }

        var campaigns: [Campaign] = []
        for file in files {
            guard let data = try? Data(contentsOf: file) else { continue }
            if let campaign = try? decoder.decode(Campaign.self, from: data) {
                campaigns.append(campaign)
            }
        }
        return campaigns.sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(_ campaign: Campaign) throws {
        var updated = campaign
        updated.updatedAt = Date()
        let data = try encoder.encode(updated)
        try data.write(to: try campaignURL(campaign.id), options: .atomic)
    }

    func delete(campaignID: UUID) throws {
        try? fileManager.removeItem(at: try campaignURL(campaignID))
        try? fileManager.removeItem(at: try ordersURL(campaignID))
    }

    // MARK: - Orders

    func loadOrders(campaignID: UUID) throws -> [Order] {
        let url = try ordersURL(campaignID)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return try decoder.decode([Order].self, from: data)
    }

    func saveOrders(_ orders: [Order], campaignID: UUID) throws {
        let data = try encoder.encode(orders)
        try data.write(to: try ordersURL(campaignID), options: .atomic)
    }

    // MARK: - Settings

    private var settingsURL: URL {
        get throws { try rootDirectory.appendingPathComponent("settings.json") }
    }

    func loadSettings() -> AppSettings {
        guard let url = try? settingsURL,
              let data = try? Data(contentsOf: url),
              let settings = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    func save(_ settings: AppSettings) throws {
        let data = try encoder.encode(settings)
        try data.write(to: try settingsURL, options: .atomic)
    }

    // MARK: - Interchange

    /// The portable form of a campaign, for moving between machines or into the
    /// desktop War Cabinet projects.
    func exportDocument(campaign: Campaign, orders: [Order]) throws -> Data {
        let document = InterchangeDocument(
            schemaVersion: InterchangeDocument.currentSchemaVersion,
            exportedAt: Date(),
            campaign: campaign,
            orders: orders
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(document)
    }

    func importDocument(_ data: Data) throws -> InterchangeDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(InterchangeDocument.self, from: data)
        guard document.schemaVersion <= InterchangeDocument.currentSchemaVersion else {
            throw StoreError.unsupportedSchema(document.schemaVersion)
        }
        return document
    }
}

// MARK: - Interchange format

/// The versioned shape a campaign takes when it leaves the device.
struct InterchangeDocument: Codable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var exportedAt: Date
    var campaign: Campaign
    var orders: [Order]
}

// MARK: - Settings

/// Player preferences that persist across campaigns.
struct AppSettings: Codable, Hashable {
    /// The emergency stop. While engaged, no order can be approved and the
    /// cabinet is muted: every recommendation becomes a note for the file.
    var emergencyStopEngaged: Bool = false
    /// Minutes before an undecided order expires.
    var orderExpiryMinutes: Int = 480
    /// Whether to keep capture sessions short by default.
    var captureTimeoutSeconds: Int = 600
    /// Reduce heavy simulation when the device reports thermal pressure.
    var respectThermalState: Bool = true
    /// Monte Carlo iterations, before thermal adjustment.
    var simulationIterations: Int = 2000

    static let `default` = AppSettings()
}

enum StoreError: LocalizedError {
    case unsupportedSchema(Int)

    var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "This campaign file was written by a newer version of War Cabinet (schema \(version)) and cannot be read."
        }
    }
}
