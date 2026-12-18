import Foundation

// MARK: - Doctrine

/// The four Call of War doctrines. Each applies percentage modifiers to every
/// unit it fields, plus specific modifiers to its iconic units.
enum Doctrine: String, Codable, CaseIterable, Identifiable {
    case allies = "Allies"
    case axis = "Axis"
    case comintern = "Comintern"
    case panAsian = "Pan-Asian"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .allies: return "ALL"
        case .axis: return "AXS"
        case .comintern: return "COM"
        case .panAsian: return "PAN"
        }
    }
}

// MARK: - Armour class

/// The armour classes damage is calculated against. `buildings`, `provinceMorale`
/// and `rocket` are not fielded units but are valid damage targets, and the game
/// computes damage against them separately.
enum ArmorClass: String, Codable, CaseIterable, Identifiable {
    case unarmored = "Unarmored"
    case lightArmor = "LightArmor"
    case heavyArmor = "HeavyArmor"
    case airplane = "Airplane"
    case ship = "Ship"
    case submarine = "Submarine"
    case buildings = "Buildings"
    case provinceMorale = "ProvinceMorale"
    case rocket = "Rocket"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .unarmored: return "Unarmored"
        case .lightArmor: return "Light Armor"
        case .heavyArmor: return "Heavy Armor"
        case .airplane: return "Aircraft"
        case .ship: return "Ship"
        case .submarine: return "Submarine"
        case .buildings: return "Buildings"
        case .provinceMorale: return "Morale"
        case .rocket: return "Rocket"
        }
    }

    /// The classes that actually appear in army composition, and therefore the
    /// ones that drive damage distribution.
    static var fieldedClasses: [ArmorClass] {
        [.unarmored, .lightArmor, .heavyArmor, .airplane, .ship, .submarine]
    }
}

// MARK: - Terrain

enum Terrain: String, Codable, CaseIterable, Identifiable {
    case plains = "plains"
    case hills = "hills"
    case mountains = "mountains"
    case forest = "forest"
    case urban = "urban"
    case sea = "sea"
    case enemyTerritory = "enemyTerritory"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .plains: return "Plains"
        case .hills: return "Hills"
        case .mountains: return "Mountains"
        case .forest: return "Forest"
        case .urban: return "Urban"
        case .sea: return "Sea"
        case .enemyTerritory: return "Enemy Territory"
        }
    }

    /// Terrain a land army can be standing on.
    static var landTerrain: [Terrain] {
        [.plains, .hills, .mountains, .forest, .urban]
    }
}

// MARK: - Resources

enum ResourceType: String, Codable, CaseIterable, Identifiable {
    case food
    case goods
    case metal
    case oil
    case rareMaterials
    case manpower
    case money

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .food: return "Food"
        case .goods: return "Goods"
        case .metal: return "Metal"
        case .oil: return "Oil"
        case .rareMaterials: return "Rare Materials"
        case .manpower: return "Manpower"
        case .money: return "Money"
        }
    }

    var abbreviation: String {
        switch self {
        case .food: return "FD"
        case .goods: return "GD"
        case .metal: return "MT"
        case .oil: return "OL"
        case .rareMaterials: return "RM"
        case .manpower: return "MP"
        case .money: return "MY"
        }
    }

    var symbolName: String {
        switch self {
        case .food: return "leaf.fill"
        case .goods: return "shippingbox.fill"
        case .metal: return "cube.fill"
        case .oil: return "drop.fill"
        case .rareMaterials: return "diamond.fill"
        case .manpower: return "person.2.fill"
        case .money: return "banknote.fill"
        }
    }

    /// The five resources shown in the game's top resource bar.
    static var stockpiled: [ResourceType] {
        [.food, .goods, .metal, .oil, .rareMaterials]
    }
}

// MARK: - Unit categories

enum UnitCategory: String, Codable, CaseIterable, Identifiable {
    case infantry = "Infantry"
    case ordnance = "Ordnance"
    case tanks = "Tanks"
    case aircraft = "Aircraft"
    case naval = "Naval"
    case secret = "Secret"

    var id: String { rawValue }

    private static let buildingNames: [UnitCategory: String] = [
        .infantry: "Barracks",
        .ordnance: "Ordnance Foundry",
        .tanks: "Tank Plant",
        .aircraft: "Aircraft Factory",
        .naval: "Naval Base",
        .secret: "Secret Lab",
    ]

    private static let symbols: [UnitCategory: String] = [
        .infantry: "figure.stand",
        .ordnance: "scope",
        .tanks: "car.fill",
        .aircraft: "airplane",
        .naval: "ferry.fill",
        .secret: "atom",
    ]

    var buildingName: String { Self.buildingNames[self] ?? rawValue }
    var symbolName: String { Self.symbols[self] ?? "square.grid.2x2" }
}

// MARK: - Combat statistics

/// A unit's damage against one armour class, for both stances.
///
/// `defense` is optional because the game reports no defensive value against
/// province morale — a unit cannot defend against morale damage.
struct DamageProfile: Codable, Hashable {
    var attack: Double
    var defense: Double?
}

/// Damage against every armour class, keyed by class.
struct CombatStatistics: Codable, Hashable {
    var values: [ArmorClass: DamageProfile]

    subscript(_ armorClass: ArmorClass) -> DamageProfile {
        values[armorClass] ?? DamageProfile(attack: 0, defense: 0)
    }

    /// The attack value used when this unit is the attacker against `target`.
    func attack(against target: ArmorClass) -> Double {
        self[target].attack
    }

    /// The defence value used when this unit is the defender against `target`.
    func defense(against target: ArmorClass) -> Double {
        self[target].defense ?? 0
    }
}

/// How a unit performs on one terrain type.
struct TerrainEffect: Codable, Hashable {
    /// Base hitpoints on this terrain. Sea halves hitpoints for land units.
    var health: Double?
    /// Multiplier applied to attack damage, e.g. +0.5 for +50%.
    var attackModifier: Double?
    /// Multiplier applied to movement speed, e.g. -0.5 for -50%.
    var speedModifier: Double?
    /// Multiplier applied to combat strength, e.g. +0.5 for +50%.
    var strengthModifier: Double?
}

// MARK: - Provenance

/// Where a number came from. This is the spine of the app's honesty: a figure is
/// either something the user's screen showed, something the game's documented
/// rules produce, or it is unknown. There is no fourth state, and nothing is
/// ever guessed into existence.
enum Provenance: String, Codable, CaseIterable {
    /// Read directly from a captured game panel.
    case observed
    /// Computed from observed values using documented game rules.
    case derived
    /// Taken from the shipped catalogue, where the doctrine figures are
    /// estimated from the wiki's doctrine table rather than read from the game.
    case estimated
    /// The panel was captured but could not be read.
    case unreadable

    var label: String {
        switch self {
        case .observed: return "Observed"
        case .derived: return "Derived"
        case .estimated: return "Estimated"
        case .unreadable: return "Unreadable"
        }
    }

    var symbolName: String {
        switch self {
        case .observed: return "eye.fill"
        case .derived: return "function"
        case .estimated: return "questionmark.diamond.fill"
        case .unreadable: return "eye.slash.fill"
        }
    }

    /// Whether a value carrying this provenance may be used in a calculation
    /// that leads to a recommendation.
    var isUsable: Bool {
        self == .observed || self == .derived
    }
}

/// A value together with where it came from.
struct Traced<Value> {
    var value: Value
    var provenance: Provenance
    var note: String?

    init(_ value: Value, _ provenance: Provenance, note: String? = nil) {
        self.value = value
        self.provenance = provenance
        self.note = note
    }
}

extension Traced: Equatable where Value: Equatable {}
extension Traced: Hashable where Value: Hashable {}
extension Traced: Codable where Value: Codable {}
