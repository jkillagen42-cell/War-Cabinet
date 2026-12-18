import Foundation

// MARK: - Nation

/// The player's own nation, as recorded for a campaign round.
struct NationProfile: Codable, Hashable {
    var name: String
    var doctrine: Doctrine
    var dayOfGame: Int
    var victoryPoints: Int
    var provinceCount: Int
    var isPremium: Bool

    static let unknown = NationProfile(
        name: "Unnamed Nation",
        doctrine: .allies,
        dayOfGame: 1,
        victoryPoints: 0,
        provinceCount: 0,
        isPremium: false
    )
}

// MARK: - Province

/// One province the player owns or has observed.
struct ProvinceRecord: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var isCapital: Bool
    var isUrban: Bool
    /// 0...100.
    var morale: Double
    /// The resource this province produces, if any.
    var produces: ResourceType?
    var terrain: Terrain
    /// Buildings known to exist, by name and level. Empty when unobserved.
    var buildings: [BuildingRecord]
    /// True when this province has been seen on a friendly-territory screen.
    var isOwned: Bool
    /// How the record was obtained.
    var provenance: Provenance
    /// When this record was last confirmed on screen.
    var observedAt: Date

    var fortificationLevel: Int {
        buildings
            .filter { $0.name.lowercased().contains("fortification") || $0.name.lowercased().contains("bunker") }
            .map(\.level)
            .max() ?? 0
    }

    /// The game's fortification damage reduction. Each level adds roughly 10%,
    /// capped at the value the wiki's protection panel reports for a maxed
    /// fortification.
    var fortificationReduction: Double {
        min(0.5, Double(fortificationLevel) * 0.1)
    }

    /// Provinces at or below this morale are at risk of uprising.
    var isMoraleCritical: Bool { morale < 40 }
}

struct BuildingRecord: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var level: Int
    var maxLevel: Int

    var isMaxed: Bool { level >= maxLevel }
    var displayName: String { level > 0 ? "\(name) L\(level)" : name }
}

// MARK: - Observed army

/// An army recorded from the map or an army panel.
struct ArmyRecord: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var owner: String
    var doctrine: Doctrine
    var isFriendly: Bool
    var units: [ArmyUnit]
    var terrain: Terrain
    /// Province the army is standing in, when known.
    var provinceName: String?
    /// Destination and arrival, when the army is moving.
    var destination: String?
    var arrivalAt: Date?
    var provenance: Provenance
    var observedAt: Date

    var totalUnits: Int { units.reduce(0) { $0 + $1.count } }

    var asCombatArmy: Army {
        Army(
            name: name,
            doctrine: doctrine,
            units: units,
            terrain: terrain,
            inCoreProvince: false,
            fortificationReduction: 0
        )
    }
}

// MARK: - Observed enemy intelligence

/// Something the player has learned about an opponent.
///
/// The distinction between `isConfirmed` and an estimate is the whole point of
/// this type: the Intelligence general must never present an inference as a
/// sighting.
struct IntelReport: Codable, Hashable, Identifiable {
    var id = UUID()
    var subject: String
    var summary: String
    /// Confirmed means the player's own screen showed it, or an in-game
    /// espionage report stated it.
    var isConfirmed: Bool
    var source: IntelSource
    var dayOfGame: Int
    var recordedAt: Date

    enum IntelSource: String, Codable, CaseIterable, Identifiable {
        case directObservation = "Direct Observation"
        case espionageReport = "Espionage Report"
        case sharedIntelligence = "Shared Intelligence"
        case inference = "Inference"

        var id: String { rawValue }

        var isFirstHand: Bool {
            self == .directObservation || self == .espionageReport
        }
    }
}

// MARK: - Economy

/// Resource stock and hourly income, as read from the resource bar.
struct EconomySnapshot: Codable, Hashable {
    var stock: [ResourceType: Double]
    var hourlyIncome: [ResourceType: Double]
    var provenance: Provenance
    var observedAt: Date

    func stock(_ resource: ResourceType) -> Double? {
        stock[resource]
    }

    func income(_ resource: ResourceType) -> Double? {
        hourlyIncome[resource]
    }

    var isEmpty: Bool { stock.isEmpty && hourlyIncome.isEmpty }

    static let unknown = EconomySnapshot(stock: [:], hourlyIncome: [:], provenance: .unreadable, observedAt: .distantPast)
}

// MARK: - Production queue

/// A unit or building currently in a production queue.
struct ProductionItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var itemName: String
    var cityName: String
    var completesAt: Date?
    var quantity: Int
    var isBuilding: Bool
}

// MARK: - Research tree

/// One research entry read from the research tree panel.
///
/// Entries are recorded by `PanelExtractor` when the panel was actually read.
/// An entry is only created when the unit, level, day of availability and cost
/// were all legible; otherwise nothing is recorded and the extractor reports
/// which figure could not be read.
struct ResearchEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    /// The unit the entry is for, as named in the catalogue.
    var unit: String
    var level: Int
    /// The day of the round on which this level becomes available.
    var dayOfAvailability: Int
    /// Resource costs shown with the entry.
    var cost: [ResourceType: Double]
    var provenance: Provenance
    var observedAt: Date
}

// MARK: - Diplomacy

/// A nation's relation to the player, as shown on the diplomacy list.
enum DiplomaticRelation: String, Codable, CaseIterable, Identifiable {
    case war = "War"
    case peace = "Peace"
    case rightOfWay = "Right of Way"
    case sharedMap = "Shared Map"
    case sharedIntelligence = "Shared Intelligence"
    case coalition = "Coalition"
    case alliance = "Alliance"
    case unknown = "Unknown"

    var id: String { rawValue }

    /// How the Diplomacy department reads the relation.
    var status: OperationalStatus {
        switch self {
        case .war: return .critical
        case .peace, .rightOfWay, .sharedMap, .sharedIntelligence: return .caution
        case .coalition, .alliance: return .sound
        case .unknown: return .unknown
        }
    }
}

/// One nation's relation to the player, read from the diplomacy list.
struct DiplomacyEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    /// The other nation, as named on the diplomacy list.
    var nation: String
    var relation: DiplomaticRelation
    var provenance: Provenance
    var observedAt: Date
}

// MARK: - Market

/// Whether a market offer is to buy or to sell the resource.
enum MarketDirection: String, Codable, CaseIterable, Identifiable {
    case buy = "Buy"
    case sell = "Sell"

    var id: String { rawValue }
}

/// One offer read from the stock market panel.
///
/// An offer is recorded only when the resource, the quantity, the price and
/// the direction were all legible; otherwise nothing is recorded and the
/// extractor reports which figure could not be read.
struct MarketOffer: Codable, Hashable, Identifiable {
    var id = UUID()
    /// The resource being traded.
    var resource: ResourceType
    /// How much of the resource the offer is for.
    var quantity: Double
    /// What the offer costs, as the market screen showed it.
    var price: Double
    var direction: MarketDirection
    var provenance: Provenance
    var observedAt: Date
}

// MARK: - Campaign

/// One game round. Separate rounds are separate campaigns, because the game
/// itself keeps them apart and mixing their intelligence would be worse than
/// keeping none.
struct Campaign: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var nation: NationProfile
    var createdAt: Date
    var updatedAt: Date

    var provinces: [ProvinceRecord]
    var armies: [ArmyRecord]
    var intel: [IntelReport]
    var economy: EconomySnapshot
    var production: [ProductionItem]
    /// Research entries read from the research tree panel.
    var research: [ResearchEntry]
    /// Nations' relations read from the diplomacy list.
    var diplomacy: [DiplomacyEntry]
    /// Offers read from the stock market panel.
    var market: [MarketOffer]

    /// Standing orders from the Supreme Commander, which every general reads
    /// before forming a recommendation.
    var objectives: [String]

    /// The last time intelligence was collected, and how much arrived.
    var lastCollection: CollectionRecord?

    init(name: String, nation: NationProfile = .unknown) {
        self.name = name
        self.nation = nation
        self.createdAt = Date()
        self.updatedAt = Date()
        self.provinces = []
        self.armies = []
        self.intel = []
        self.economy = .unknown
        self.production = []
        self.research = []
        self.diplomacy = []
        self.market = []
        self.objectives = []
        self.lastCollection = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, nation, createdAt, updatedAt
        case provinces, armies, intel, economy, production
        case research, diplomacy, market, objectives, lastCollection
    }

    /// Campaigns saved before the research tree and diplomacy list were
    /// extracted have no such keys; they decode as empty rather than failing,
    /// so an older campaign file still opens.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        nation = try container.decode(NationProfile.self, forKey: .nation)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        provinces = try container.decode([ProvinceRecord].self, forKey: .provinces)
        armies = try container.decode([ArmyRecord].self, forKey: .armies)
        intel = try container.decode([IntelReport].self, forKey: .intel)
        economy = try container.decode(EconomySnapshot.self, forKey: .economy)
        production = try container.decode([ProductionItem].self, forKey: .production)
        research = try container.decodeIfPresent([ResearchEntry].self, forKey: .research) ?? []
        diplomacy = try container.decodeIfPresent([DiplomacyEntry].self, forKey: .diplomacy) ?? []
        market = try container.decodeIfPresent([MarketOffer].self, forKey: .market) ?? []
        objectives = try container.decode([String].self, forKey: .objectives)
        lastCollection = try container.decodeIfPresent(CollectionRecord.self, forKey: .lastCollection)
    }

    var friendlyArmies: [ArmyRecord] { armies.filter(\.isFriendly) }
    var enemyArmies: [ArmyRecord] { armies.filter { !$0.isFriendly } }

    var ownedProvinces: [ProvinceRecord] { provinces.filter(\.isOwned) }

    var averageMorale: Double? {
        let owned = ownedProvinces
        guard !owned.isEmpty else { return nil }
        return owned.map(\.morale).reduce(0, +) / Double(owned.count)
    }

    /// Provinces that need attention, worst first.
    var criticalProvinces: [ProvinceRecord] {
        ownedProvinces
            .filter { $0.isMoraleCritical }
            .sorted { $0.morale < $1.morale }
    }

    /// Total units fielded, across all friendly armies.
    var friendlyUnitCount: Int {
        friendlyArmies.reduce(0) { $0 + $1.totalUnits }
    }

    /// The armour-class mix of the player's whole army, by unit count.
    var friendlyComposition: [ArmorClass: Int] {
        var counts: [ArmorClass: Int] = [:]
        for army in friendlyArmies {
            for unit in army.units {
                guard let record = UnitCatalogue.shared
                    .resolve(unit: unit.unit, level: unit.level, doctrine: army.doctrine)
                    .record else { continue }
                counts[record.armorClass, default: 0] += unit.count
            }
        }
        return counts
    }
}

/// A record of one collection session, so a briefing can say how fresh its
/// intelligence is.
struct CollectionRecord: Codable, Hashable {
    var startedAt: Date
    var endedAt: Date
    var framesRead: Int
    var framesUnreadable: Int
    var recordsCreated: Int
    var recordsUpdated: Int

    var duration: TimeInterval { endedAt.timeIntervalSince(startedAt) }
}
