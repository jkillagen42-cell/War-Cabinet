import Foundation

// MARK: - Catalogue records

/// One unit at one level for one doctrine, as it exists in the shipped catalogue.
///
/// `provenance` is per-record rather than per-catalogue: the Allies figures are
/// transcribed from published stat tables and are `.observed`, while the other
/// three doctrines are produced by applying the wiki's doctrine percentage table
/// to those figures and are therefore `.estimated`. Carrying the flag on the
/// record means the UI can never accidentally present an estimate as a fact.
struct UnitRecord: Codable, Identifiable, Hashable {
    var id: String { "\(doctrine.rawValue)|\(genericName)|\(level)|\(mode ?? "")" }

    var genericName: String
    var unitName: String
    var level: Int
    var doctrine: Doctrine
    var category: UnitCategory
    var armorClass: ArmorClass
    var hitpoints: Double
    var averageDamage: Double
    var production: ProductionInfo
    var specialProperties: [String]
    var combat: CombatStatistics
    var terrain: [Terrain: TerrainEffect]
    /// Multi-mode units: Paratroopers exist as both infantry and aircraft.
    var mode: String?
    var provenance: Provenance

    /// Whether this unit can be produced normally, or only exists as a booster card.
    var isBoosterOnly: Bool {
        specialProperties.contains("Booster Only")
    }

    func terrainEffect(_ terrain: Terrain) -> TerrainEffect {
        self.terrain[terrain] ?? TerrainEffect(health: hitpoints, attackModifier: nil, speedModifier: nil, strengthModifier: nil)
    }
}

struct ProductionInfo: Codable, Hashable {
    var costs: [ResourceType: Double]
    var minTimeInSeconds: Double

    /// The game's upgrade rule: 50% of the production cost and 50% of the
    /// production time of the target level.
    var upgradeCosts: [ResourceType: Double] {
        costs.mapValues { $0 * 0.5 }
    }

    var upgradeTimeInSeconds: Double {
        minTimeInSeconds * 0.5
    }

    func cost(_ resource: ResourceType) -> Double {
        costs[resource] ?? 0
    }
}

// MARK: - Doctrine modifiers

/// The percentage adjustments a doctrine applies, transcribed from the wiki's
/// doctrine table. Values are percentages, so `15` means +15%.
///
/// The wiki states that a doctrine's general strengths and weaknesses apply to
/// all of its units, and that a unit's own additional advantages are added on
/// top before the total is applied. `DoctrineResolver` implements exactly that.
struct DoctrineModifiers: Codable, Hashable {
    /// Applied to every unit of the doctrine.
    var overall: ModifierSet
    /// Applied in addition to `overall`, keyed by generic unit name.
    var perUnit: [String: ModifierSet]
}

/// One doctrine's adjustments. All fields are percentages.
struct ModifierSet: Codable, Hashable {
    /// Damage adjustment against every armour class.
    var damageAll: Double = 0
    /// Damage adjustment against specific armour classes, added to `damageAll`.
    var damageByClass: [ArmorClass: Double] = [:]
    var hitpoints: Double = 0
    var productionCost: Double = 0
    var productionTime: Double = 0
    /// Terrain strength adjustment applied to every terrain.
    var terrainAll: Double = 0
    /// Terrain strength adjustment for specific terrain.
    var terrainByType: [Terrain: Double] = [:]

    var isEmpty: Bool {
        damageAll == 0 && damageByClass.isEmpty && hitpoints == 0
            && productionCost == 0 && productionTime == 0
            && terrainAll == 0 && terrainByType.isEmpty
    }

    /// The wiki's rule: a unit's own advantages are added to the doctrine's
    /// general ones before the total is applied.
    static func + (lhs: ModifierSet, rhs: ModifierSet) -> ModifierSet {
        var result = lhs
        result.damageAll += rhs.damageAll
        for (key, value) in rhs.damageByClass {
            result.damageByClass[key, default: 0] += value
        }
        result.hitpoints += rhs.hitpoints
        result.productionCost += rhs.productionCost
        result.productionTime += rhs.productionTime
        result.terrainAll += rhs.terrainAll
        for (key, value) in rhs.terrainByType {
            result.terrainByType[key, default: 0] += value
        }
        return result
    }
}

// MARK: - Catalogue container

/// The shape of an exported catalogue. The app loads a compact text catalogue at
/// launch; this type exists so a catalogue can also be exported and diffed as
/// JSON during maintenance.
struct UnitCatalogueFile: Codable {
    var schemaVersion: Int
    var gameVersion: String
    var generatedAt: String
    var sourceNote: String
    var records: [UnitRecord]
    var doctrineModifiers: [Doctrine: DoctrineModifiers]
}

// MARK: - Doctrine resolution

/// Applies a doctrine's modifiers to a base unit record.
///
/// Percentages are converted into multipliers. Hitpoints, cost and time are
/// direct scales. Damage is scaled per armour class: the doctrine's general
/// damage adjustment and the unit's specific adjustment are added together and
/// applied once, per the wiki's stated rule. Terrain strength adjustments are
/// additive on the existing modifier rather than multiplicative, because the
/// game expresses them as percentage points.
enum DoctrineResolver {

    /// Applies a doctrine's modifiers to `base`, which is always an Allies
    /// record. `target` names the doctrine being resolved.
    static func apply(modifiers doctrine: DoctrineModifiers,
                      target: Doctrine,
                      unit: String,
                      to base: UnitRecord) -> UnitRecord {
        let unitSpecific = doctrine.perUnit[unit] ?? ModifierSet()
        let combined = doctrine.overall + unitSpecific

        var record = base
        record.doctrine = target
        record.provenance = .estimated

        // Hitpoints.
        record.hitpoints = scale(base.hitpoints, by: combined.hitpoints)

        // Production cost, applied uniformly to every resource, and time.
        record.production.costs = base.production.costs.mapValues {
            scale($0, by: combined.productionCost)
        }
        record.production.minTimeInSeconds = scale(base.production.minTimeInSeconds, by: combined.productionTime)

        // Damage, per armour class.
        var combat: [ArmorClass: DamageProfile] = [:]
        for armor in ArmorClass.allCases {
            let profile = base.combat[armor]
            let adjustment = combined.damageAll + (combined.damageByClass[armor] ?? 0)
            combat[armor] = DamageProfile(
                attack: scale(profile.attack, by: adjustment),
                defense: profile.defense.map { scale($0, by: adjustment) }
            )
        }
        record.combat = CombatStatistics(values: combat)
        record.averageDamage = scale(base.averageDamage, by: combined.damageAll)

        // Terrain strength, additive in percentage points.
        var terrain: [Terrain: TerrainEffect] = base.terrain
        for (terrainType, effect) in base.terrain {
            let addition = combined.terrainAll + (combined.terrainByType[terrainType] ?? 0)
            guard addition != 0 else { continue }
            var updated = effect
            updated.strengthModifier = (effect.strengthModifier ?? 0) + addition / 100.0
            terrain[terrainType] = updated
        }
        record.terrain = terrain

        return record
    }

    /// Applies a percentage adjustment, e.g. `scale(100, by: -30)` is 70.
    static func scale(_ value: Double, by percent: Double) -> Double {
        guard percent != 0 else { return value }
        let result = value * (1 + percent / 100.0)
        // The source tables carry one decimal place; keep figures comparable.
        return (result * 10).rounded() / 10
    }
}
