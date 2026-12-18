import Foundation

// MARK: - Round result

/// The state of one army after a round, and what it lost.
struct ArmyState: Codable, Hashable {
    /// Remaining hitpoints per unit type, in the army's unit order.
    var hitpoints: [Double]
    var counts: [Int]
    var maxHitpoints: [Double]

    var totalUnits: Int { counts.reduce(0, +) }
    var isDestroyed: Bool { totalUnits == 0 }

    /// Mean health across surviving units, for display.
    var healthFraction: Double {
        var current = 0.0
        var maximum = 0.0
        for index in counts.indices where counts[index] > 0 {
            current += hitpoints[index]
            maximum += maxHitpoints[index]
        }
        return maximum > 0 ? current / maximum : 0
    }
}

/// One exchange of damage.
struct CombatRound {
    var attackDamage: Double
    var defenseDamage: Double
    var randomFactor: Double
}

/// The full trace of a battle, which the UI charts and the advisors cite.
struct BattleResult {
    var rounds: [CombatRound]
    var attackerBefore: ArmyState
    var defenderBefore: ArmyState
    var attackerAfter: ArmyState
    var defenderAfter: ArmyState
    var attackerWon: Bool
    var exchangeCount: Int
    /// Game-time length of the battle in minutes.
    var durationMinutes: Double

    var attackerLosses: [Int] {
        zip(attackerBefore.counts, attackerAfter.counts).map { max(0, $0 - $1) }
    }

    var defenderLosses: [Int] {
        zip(defenderBefore.counts, defenderAfter.counts).map { max(0, $0 - $1) }
    }
}

// MARK: - Engine

/// A documented, versioned implementation of Call of War's combat resolution.
///
/// Every step below is traceable to the game's published rules
/// (wiki.callofwar.com/wiki/COMBAT). The sequence per round is:
///
/// 1. Sum damage potential for each army against each armour class.
/// 2. Apply a random factor of -20% to +20%, rolled fresh each round.
/// 3. Reduce by the army's damage efficiency (health and the ten-unit rule).
/// 4. Apply the receiving army's protection: fortifications and core defence.
/// 5. Distribute the damage across the target's armour classes by composition.
/// 6. Within a class, distribute by unit-type share; apply to hitpoints.
/// 7. Destroy units whose share of the damage exceeds their remaining hitpoints.
///
/// The engine is deterministic given a seed, so a result can be re-run and
/// audited. Uncertainty is expressed by running many seeded battles, not by
/// returning loose language.
enum CombatEngine {

    /// Bumped whenever the rules encoded here change, so results can be
    /// interpreted against the rules that produced them.
    static let rulesVersion = "cow-1.0"

    /// Damage dropped below this value never destroys a unit, which keeps the
    /// loop from stalling on microscopic remaining damage.
    private static let minimumDamage: Double = 0.0001

    // MARK: Single battle

    static func resolve(attacker: Army,
                        defender: Army,
                        stance: CombatStance,
                        seed: UInt64 = 0,
                        maxRounds: Int = 400,
                        catalogue: UnitCatalogue = .shared) -> BattleResult {
        var random = SeededRandom(seed: seed)

        var attackerState = initialState(for: attacker, catalogue: catalogue)
        var defenderState = initialState(for: defender, catalogue: catalogue)

        let attackerBefore = attackerState
        let defenderBefore = defenderState
        var rounds: [CombatRound] = []

        var exchanges = 0
        while exchanges < maxRounds && !attackerState.isDestroyed && !defenderState.isDestroyed {
            let attackerArmy = withState(attacker, attackerState)
            let defenderArmy = withState(defender, defenderState)

            let attackerPotential = DamageCalculator.potential(for: attackerArmy, catalogue: catalogue)
            let defenderPotential = DamageCalculator.potential(for: defenderArmy, catalogue: catalogue)

            let attackerComposition = composition(of: defenderState, army: defender, catalogue: catalogue)
            let defenderComposition = composition(of: attackerState, army: attacker, catalogue: catalogue)

            // Damage each side deals, summed across the classes it actually faces.
            let attackerOut = offensiveDamage(potential: attackerPotential,
                                              targetComposition: attackerComposition,
                                              stanceMultiplier: stance.damageMultiplier)
            let defenderOut = defensiveDamage(potential: defenderPotential,
                                              targetComposition: defenderComposition,
                                              stance: stance)

            // Random factor, one per side per round.
            let attackerRoll = random.double(in: -0.2...0.2)
            let defenderRoll = random.double(in: -0.2...0.2)

            var attackDamage = attackerOut * (1 + attackerRoll)
            var defenseDamage = defenderOut * (1 + defenderRoll)

            // Protection: fortifications and core province defence reduce incoming
            // damage. Air strikes land after the defender's damage is applied.
            let attackerProtection = protection(of: attacker)
            let defenderProtection = protection(of: defender)

            switch stance {
            case .mutual:
                // Both applied simultaneously; neither reduction can prevent a blow.
                attackDamage *= (1 - defenderProtection)
                defenseDamage *= (1 - attackerProtection)
                applyDamage(attackDamage, to: &defenderState, army: defender, catalogue: catalogue)
                applyDamage(defenseDamage, to: &attackerState, army: attacker, catalogue: catalogue)
            case .attackerOnly:
                attackDamage *= (1 - defenderProtection)
                applyDamage(attackDamage, to: &defenderState, army: defender, catalogue: catalogue)
                defenseDamage *= (1 - attackerProtection)
                applyDamage(defenseDamage, to: &attackerState, army: attacker, catalogue: catalogue)
            case .airAttack:
                // The defender strikes first, so the aircraft can lose efficiency
                // before it delivers its own damage.
                defenseDamage *= (1 - attackerProtection)
                applyDamage(defenseDamage, to: &attackerState, army: attacker, catalogue: catalogue)
                attackDamage *= (1 - defenderProtection)
                applyDamage(attackDamage, to: &defenderState, army: defender, catalogue: catalogue)
            case .airPatrol:
                attackDamage *= (1 - defenderProtection)
                defenseDamage *= (1 - attackerProtection)
                applyDamage(attackDamage, to: &defenderState, army: defender, catalogue: catalogue)
                applyDamage(defenseDamage, to: &attackerState, army: attacker, catalogue: catalogue)
            }

            rounds.append(CombatRound(
                attackDamage: attackDamage,
                defenseDamage: defenseDamage,
                randomFactor: attackerRoll
            ))
            exchanges += 1
        }

        return BattleResult(
            rounds: rounds,
            attackerBefore: attackerBefore,
            defenderBefore: defenderBefore,
            attackerAfter: attackerState,
            defenderAfter: defenderState,
            attackerWon: defenderState.isDestroyed && !attackerState.isDestroyed,
            exchangeCount: exchanges,
            durationMinutes: Double(exchanges) * stance.intervalMinutes
        )
    }

    // MARK: Helpers

    private static func protection(of army: Army) -> Double {
        let core = army.inCoreProvince ? 0.15 : 0.0
        // Fortification and core defence stack additively, capped below certainty.
        return min(0.95, core + army.fortificationReduction)
    }

    /// Damage dealt by an army attacking, summed over the target's armour classes.
    ///
    /// The game distributes attack damage across the target's classes by
    /// composition, so the effective figure is the sum of (potential against a
    /// class × that class's share of the target).
    ///
    /// The classes are summed in the fixed `ArmorClass.allCases` order rather
    /// than by iterating the composition dictionary. Dictionary iteration order
    /// is not stable across runs, let alone across languages, and floating-point
    /// addition is not associative: summing in two different orders yields
    /// results differing in the last bits, which is enough to move a
    /// unit-destruction threshold by one round. The Windows port failed parity on
    /// naval battles for exactly this reason until both sides were pinned here.
    private static func offensiveDamage(potential: DamagePotential,
                                        targetComposition: [ArmorClass: Double],
                                        stanceMultiplier: Double) -> Double {
        var total = 0.0
        for armor in ArmorClass.allCases {
            guard let share = targetComposition[armor], share > 0 else { continue }
            total += potential.attack(against: armor) * share
        }
        // An army facing no fielded class still deals its unarmored damage.
        if total == 0 {
            total = potential.attack(against: .unarmored)
        }
        return total * stanceMultiplier
    }

    /// Damage dealt by an army defending.
    ///
    /// Defence damage is not distributed by the attacker's composition: the
    /// defender returns fire against whatever is attacking it, summing across the
    /// attacking army's classes. Summed in `ArmorClass.allCases` order for the
    /// reason given on `offensiveDamage`.
    private static func defensiveDamage(potential: DamagePotential,
                                        targetComposition: [ArmorClass: Double],
                                        stance: CombatStance) -> Double {
        var total = 0.0
        for armor in ArmorClass.allCases {
            guard let share = targetComposition[armor], share > 0 else { continue }
            total += potential.defense(against: armor) * share
        }
        if total == 0 {
            total = potential.defense(against: .unarmored)
        }
        return total * stance.damageMultiplier
    }

    /// The share of an army's units in each armour class — the composition used
    /// to distribute incoming damage.
    static func composition(of state: ArmyState,
                            army: Army,
                            catalogue: UnitCatalogue = .shared) -> [ArmorClass: Double] {
        var counts: [ArmorClass: Int] = [:]
        var total = 0
        for (index, entry) in army.units.enumerated() where index < state.counts.count {
            let remaining = state.counts[index]
            guard remaining > 0 else { continue }
            guard let record = catalogue.resolve(unit: entry.unit, level: entry.level, doctrine: army.doctrine).record else {
                continue
            }
            counts[record.armorClass, default: 0] += remaining
            total += remaining
        }
        guard total > 0 else { return [:] }
        return counts.mapValues { Double($0) / Double(total) }
    }

    /// Applies damage to an army, distributing it by armour class then by unit
    /// type within that class, and destroying units that lose their hitpoints.
    static func applyDamage(_ damage: Double,
                            to state: inout ArmyState,
                            army: Army,
                            catalogue: UnitCatalogue = .shared) {
        guard damage > minimumDamage else { return }

        let composition = composition(of: state, army: army, catalogue: catalogue)
        guard !composition.isEmpty else { return }

        // Classes are walked in the fixed ArmorClass.allCases order. Each class is
        // damaged independently, so the order changes no single class's
        // arithmetic — but it does make the sequence of mutations identical on
        // both platforms, which keeps a replayed battle reproducible.
        for armor in ArmorClass.allCases {
            guard let share = composition[armor] else { continue }
            let classDamage = damage * share
            guard classDamage > minimumDamage else { continue }

            // Indices of this armour class within the army.
            var members: [(index: Int, record: UnitRecord, count: Int)] = []
            for (index, entry) in army.units.enumerated() where index < state.counts.count {
                guard state.counts[index] > 0 else { continue }
                guard let record = catalogue.resolve(unit: entry.unit, level: entry.level, doctrine: army.doctrine).record else { continue }
                guard record.armorClass == armor else { continue }
                members.append((index, record, state.counts[index]))
            }
            guard !members.isEmpty else { continue }

            let totalInClass = members.reduce(0) { $0 + $1.count }
            guard totalInClass > 0 else { continue }

            for member in members {
                let unitDamage = classDamage * (Double(member.count) / Double(totalInClass))

                // Damage is spread evenly across units of the type.
                state.hitpoints[member.index] -= unitDamage

                // Units are destroyed only once the type as a whole falls below
                // half its hitpoints, and then only as many as the damage allows.
                let maximum = state.maxHitpoints[member.index]
                let threshold = maximum * 0.5
                let current = state.hitpoints[member.index]
                guard current < threshold, maximum > 0 else { continue }

                let perUnitRemaining = current / Double(state.counts[member.index])
                if perUnitRemaining <= 0 {
                    let lost = min(state.counts[member.index], Int((-current / (maximum / Double(state.counts[member.index]))).rounded(.up)))
                    state.counts[member.index] -= lost
                    state.hitpoints[member.index] = max(0, current)
                    if state.counts[member.index] <= 0 {
                        state.counts[member.index] = 0
                        state.hitpoints[member.index] = 0
                    }
                }
            }
        }
    }

    /// Initial hitpoint totals per unit type.
    static func initialState(for army: Army, catalogue: UnitCatalogue = .shared) -> ArmyState {
        var hitpoints: [Double] = []
        var counts: [Int] = []
        var maxHitpoints: [Double] = []

        for entry in army.units {
            let record = catalogue.resolve(unit: entry.unit, level: entry.level, doctrine: army.doctrine).record
            let perUnit = record?.hitpoints ?? 1
            let total = perUnit * Double(entry.count) * entry.healthFraction
            hitpoints.append(total)
            maxHitpoints.append(perUnit * Double(entry.count))
            counts.append(entry.count)
        }
        return ArmyState(hitpoints: hitpoints, counts: counts, maxHitpoints: maxHitpoints)
    }

    /// Rebuilds an army carrying the current health of each unit type, so the
    /// next round's damage efficiency reflects losses.
    static func withState(_ army: Army, _ state: ArmyState) -> Army {
        var copy = army
        copy.units = army.units.enumerated().map { index, entry in
            var updated = entry
            guard index < state.counts.count, index < state.hitpoints.count else { return updated }
            updated.count = state.counts[index]
            let maximum = state.maxHitpoints[index]
            updated.healthFraction = maximum > 0 ? max(0, min(1, state.hitpoints[index] / maximum)) : 0
            return updated
        }
        return copy
    }
}

// MARK: - Deterministic randomness

/// A small, fast, reproducible generator. Determinism matters here: a battle the
/// user is shown must be re-runnable, and a Monte Carlo run must be repeatable
/// from its seed.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        // A zero seed would stick at zero for a plain xorshift.
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    /// A double in 0..<1.
    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + unit() * (range.upperBound - range.lowerBound)
    }
}
