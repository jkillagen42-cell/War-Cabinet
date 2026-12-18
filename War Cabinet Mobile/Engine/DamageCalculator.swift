import Foundation

// MARK: - Army model

/// One unit type present in an army, with how many and how healthy.
struct ArmyUnit: Codable, Hashable, Identifiable {
    var id = UUID()
    var unit: String
    var level: Int
    var count: Int
    /// Current hitpoints as a fraction of maximum, 0...1. The game lowers damage
    /// efficiency as hitpoints fall, so this matters as much as the count.
    var healthFraction: Double

    init(id: UUID = UUID(), unit: String, level: Int, count: Int, healthFraction: Double = 1.0) {
        self.id = id
        self.unit = unit
        self.level = level
        self.count = count
        self.healthFraction = max(0, min(1, healthFraction))
    }
}

/// An army as the combat engine sees it.
struct Army: Codable, Hashable {
    var name: String
    var doctrine: Doctrine
    var units: [ArmyUnit]
    var terrain: Terrain
    /// A core province of the army's own nation grants +15% damage potential and
    /// +15% damage reduction.
    var inCoreProvince: Bool
    /// Fortification or bunker damage reduction at the province centre, 0...1.
    var fortificationReduction: Double

    init(name: String,
         doctrine: Doctrine,
         units: [ArmyUnit],
         terrain: Terrain = .plains,
         inCoreProvince: Bool = false,
         fortificationReduction: Double = 0) {
        self.name = name
        self.doctrine = doctrine
        self.units = units
        self.terrain = terrain
        self.inCoreProvince = inCoreProvince
        self.fortificationReduction = max(0, min(0.95, fortificationReduction))
    }

    var totalUnits: Int {
        units.reduce(0) { $0 + $1.count }
    }

    var isEmpty: Bool {
        totalUnits == 0
    }
}

// MARK: - Combat stance

/// How the battle is joined. The game applies different damage orderings to
/// each, and the difference is large enough that conflating them would produce
/// wrong advice.
enum CombatStance: String, Codable, CaseIterable, Identifiable {
    /// Both armies attack each other: two combat cycles run at once.
    case mutual
    /// The attacker attacks; the defender only returns defensive damage.
    case attackerOnly
    /// Aircraft attacking land or sea: the defender's damage lands first.
    case airAttack
    /// Aircraft patrolling: half damage every 15 minutes instead of 30.
    case airPatrol

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mutual: return "Mutual Engagement"
        case .attackerOnly: return "Attacker vs. Defender"
        case .airAttack: return "Air Strike"
        case .airPatrol: return "Air Patrol"
        }
    }

    var detail: String {
        switch self {
        case .mutual:
            return "Both sides attack. Two combat cycles run at once, so the battle resolves twice as fast."
        case .attackerOnly:
            return "The attacker attacks; the defender returns defensive damage only."
        case .airAttack:
            return "Aircraft attack. The defender's damage is applied first, then the aircraft's."
        case .airPatrol:
            return "Aircraft patrol. Half damage is dealt every 15 minutes, and return fire is halved too."
        }
    }

    /// Minutes of game time between damage exchanges.
    var intervalMinutes: Double {
        self == .airPatrol ? 15 : 30
    }

    /// Patrol halves both sides' damage.
    var damageMultiplier: Double {
        self == .airPatrol ? 0.5 : 1.0
    }
}

// MARK: - Damage efficiency

/// The damage potential of one army against every armour class, plus the
/// efficiency that produced it.
struct DamagePotential {
    /// Attack damage against each armour class, already reduced by efficiency.
    var attack: [ArmorClass: Double]
    /// Defence damage against each armour class, already reduced by efficiency.
    var defense: [ArmorClass: Double]
    /// Efficiency actually applied, per armour class, 0...1.
    var attackEfficiency: [ArmorClass: Double]
    var defenseEfficiency: [ArmorClass: Double]

    func attack(against armor: ArmorClass) -> Double { attack[armor] ?? 0 }
    func defense(against armor: ArmorClass) -> Double { defense[armor] ?? 0 }
}

/// Computes damage potential exactly as the game documents it.
///
/// The order of operations matters and is fixed by the wiki:
/// 1. Sum each unit's base damage against the target class, multiplied by count,
///    terrain strength modifier and the core-province bonus.
/// 2. Keep only the ten strongest contributions per class — an army larger than
///    ten units cannot bring all of them to bear.
/// 3. Divide by the total to get damage efficiency.
/// 4. Multiply by the health-based efficiency.
enum DamageCalculator {

    /// Health efficiency: 100% at full health, falling linearly to 20% near zero.
    static func healthEfficiency(_ fraction: Double) -> Double {
        let clamped = max(0, min(1, fraction))
        return 0.2 + 0.8 * clamped
    }

    static func potential(for army: Army, catalogue: UnitCatalogue = .shared) -> DamagePotential {
        var attack: [ArmorClass: Double] = [:]
        var defense: [ArmorClass: Double] = [:]
        var attackEfficiency: [ArmorClass: Double] = [:]
        var defenseEfficiency: [ArmorClass: Double] = [:]

        // Resolve every unit once.
        var resolved: [(record: UnitRecord, count: Int, health: Double)] = []
        for entry in army.units where entry.count > 0 {
            guard let record = catalogue.resolve(unit: entry.unit, level: entry.level, doctrine: army.doctrine).record else {
                continue
            }
            resolved.append((record, entry.count, entry.healthFraction))
        }

        for armor in ArmorClass.allCases {
            // Contribution of one unit of each type against this armour class.
            var contributions: [(attack: Double, defense: Double)] = []
            for item in resolved {
                let terrain = item.record.terrainEffect(army.terrain)
                let terrainStrength = 1 + (terrain.strengthModifier ?? 0)
                let coreBonus = army.inCoreProvince ? 1.15 : 1.0
                let multiplier = terrainStrength * coreBonus

                let perUnitAttack = item.record.combat.attack(against: armor) * multiplier
                let perUnitDefense = item.record.combat.defense(against: armor) * multiplier

                // Each unit in the stack contributes separately, so a stack of 40
                // contributes forty entries and the ten-strongest rule bites.
                for _ in 0..<item.count {
                    contributions.append((perUnitAttack, perUnitDefense))
                }
            }

            guard !contributions.isEmpty else {
                attack[armor] = 0
                defense[armor] = 0
                attackEfficiency[armor] = 1
                defenseEfficiency[armor] = 1
                continue
            }

            // The game uses the ten strongest attack and defence values per class.
            let topAttack = contributions.map(\.attack).sorted(by: >).prefix(10)
            let topDefense = contributions.map(\.defense).sorted(by: >).prefix(10)

            let totalAttack = contributions.reduce(0) { $0 + $1.attack }
            let totalDefense = contributions.reduce(0) { $0 + $1.defense }

            let attackSum = topAttack.reduce(0, +)
            let defenseSum = topDefense.reduce(0, +)

            let attackEff = totalAttack > 0 ? attackSum / totalAttack : 1
            let defenseEff = totalDefense > 0 ? defenseSum / totalDefense : 1

            // Health efficiency is per unit type, weighted by contribution.
            let healthEff = weightedHealthEfficiency(resolved, armor: armor, army: army, isAttack: true)

            attack[armor] = attackSum * healthEff
            defense[armor] = defenseSum * weightedHealthEfficiency(resolved, armor: armor, army: army, isAttack: false)
            attackEfficiency[armor] = attackEff * healthEff
            defenseEfficiency[armor] = defenseEff * weightedHealthEfficiency(resolved, armor: armor, army: army, isAttack: false)
        }

        return DamagePotential(
            attack: attack,
            defense: defense,
            attackEfficiency: attackEfficiency,
            defenseEfficiency: defenseEfficiency
        )
    }

    /// Health efficiency averaged across the army, weighted by each unit type's
    /// damage contribution against the class in question.
    private static func weightedHealthEfficiency(
        _ resolved: [(record: UnitRecord, count: Int, health: Double)],
        armor: ArmorClass,
        army: Army,
        isAttack: Bool
    ) -> Double {
        var weighted = 0.0
        var total = 0.0
        for item in resolved {
            let perUnit = isAttack
                ? item.record.combat.attack(against: armor)
                : item.record.combat.defense(against: armor)
            let weight = perUnit * Double(item.count)
            guard weight > 0 else { continue }
            weighted += weight * healthEfficiency(item.health)
            total += weight
        }
        return total > 0 ? weighted / total : 1.0
    }
}
