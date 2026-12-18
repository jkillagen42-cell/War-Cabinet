import Foundation

// MARK: - Simulation

/// The result of running one engagement many times.
///
/// A single battle result is a story about one possible battle. This is a
/// distribution, and the app always presents it as one — never as a guaranteed
/// victory.
struct SimulationResult {
    var iterations: Int
    var attackerWins: Int
    var defenderWins: Int
    var mutualDestruction: Int

    /// Expected surviving attacker units, averaged across runs.
    var expectedAttackerSurvivors: Double
    var expectedDefenderSurvivors: Double

    /// The 10th and 90th percentile of attacker losses, as unit counts.
    var attackerLossLow: Double
    var attackerLossHigh: Double

    var winProbability: Double {
        iterations > 0 ? Double(attackerWins) / Double(iterations) : 0
    }

    var lossProbability: Double {
        iterations > 0 ? Double(defenderWins) / Double(iterations) : 0
    }

    var drawProbability: Double {
        iterations > 0 ? Double(mutualDestruction) / Double(iterations) : 0
    }

    var medianAttackerLoss: Double {
        (attackerLossLow + attackerLossHigh) / 2
    }

    /// How the result should be spoken about. Anything short of near-certainty
    /// is described as uncertain, and nothing here says "will".
    var verdict: String {
        switch winProbability {
        case 0.9...: return "Heavily favoured"
        case 0.7..<0.9: return "Favoured"
        case 0.45..<0.7: return "Close to even"
        case 0.2..<0.45: return "Unfavourable"
        default: return "Heavily unfavourable"
        }
    }

    var certaintyNote: String {
        if winProbability >= 0.9 {
            return "Even a heavily favoured attack can be lost to the ±20% combat roll. Commit only what you can afford to lose."
        }
        if winProbability <= 0.2 {
            return "This attack is likely to fail. If it must be made, change the conditions first: more anti-armour, better terrain, or a weaker target."
        }
        return "This is close enough that a few unlucky rolls decide it. Reinforce, or do not start it."
    }
}

/// Runs an engagement repeatedly with different random rolls.
enum CombatSimulator {

    /// Default iteration count used when the caller has no opinion.
    static let defaultIterations = 2000

    /// Chooses an iteration count that respects the device's thermal state.
    ///
    /// The iPhone 11 is an A13 with no active cooling. Running thousands of
    /// battles is cheap, but doing it repeatedly on a hot phone is not free, and
    /// the honest thing to do is fewer of them and say so.
    static func iterationBudget(requested: Int, respectThermalState: Bool) -> Int {
        guard respectThermalState else { return max(100, requested) }
        switch ProcessInfo.processInfo.thermalState {
        case .critical:
            return min(requested, 250)
        case .serious:
            return min(requested, 750)
        case .fair:
            return min(requested, 1500)
        default:
            return max(100, requested)
        }
    }

    /// Runs the engagement. `seed` makes the whole run reproducible, so the same
    /// inputs always produce the same distribution.
    static func run(attacker: Army,
                    defender: Army,
                    stance: CombatStance,
                    iterations: Int = defaultIterations,
                    seed: UInt64 = 0x5EED) -> SimulationResult {
        let count = max(1, iterations)
        var random = SeededRandom(seed: seed)

        var attackerWins = 0
        var defenderWins = 0
        var draws = 0

        var attackerSurvivors = 0.0
        var defenderSurvivors = 0.0
        var attackerLosses: [Double] = []
        attackerLosses.reserveCapacity(count)

        let attackerStart = attacker.totalUnits
        let defenderStart = defender.totalUnits

        for _ in 0..<count {
            // A fresh seed per run, drawn from the parent generator so the whole
            // simulation is reproducible from one number.
            let runSeed = random.next()

            let result = CombatEngine.resolve(
                attacker: attacker,
                defender: defender,
                stance: stance,
                seed: runSeed
            )

            if result.attackerWon {
                attackerWins += 1
            } else if result.defenderBefore.totalUnits > 0 && result.attackerBefore.totalUnits > 0
                        && result.attackerAfter.isDestroyed && result.defenderAfter.isDestroyed {
                draws += 1
            } else if result.attackerAfter.isDestroyed {
                defenderWins += 1
            } else if result.defenderAfter.isDestroyed {
                attackerWins += 1
            } else {
                // Neither destroyed within the round cap: the defender held.
                defenderWins += 1
            }

            attackerSurvivors += Double(result.attackerAfter.totalUnits)
            defenderSurvivors += Double(result.defenderAfter.totalUnits)
            attackerLosses.append(Double(attackerStart - result.attackerAfter.totalUnits))
        }

        attackerLosses.sort()

        let lowIndex = min(attackerLosses.count - 1, Int(Double(attackerLosses.count) * 0.1))
        let highIndex = min(attackerLosses.count - 1, Int(Double(attackerLosses.count) * 0.9))

        _ = defenderStart

        return SimulationResult(
            iterations: count,
            attackerWins: attackerWins,
            defenderWins: defenderWins,
            mutualDestruction: draws,
            expectedAttackerSurvivors: attackerSurvivors / Double(count),
            expectedDefenderSurvivors: defenderSurvivors / Double(count),
            attackerLossLow: attackerLosses[max(0, lowIndex)],
            attackerLossHigh: attackerLosses[max(0, highIndex)]
        )
    }

    /// The seed every comparison uses.
    ///
    /// It is the same for every candidate, so the ranks follow the
    /// compositions rather than the rolls, and the same comparison can be
    /// re-run to reproduce every figure exactly.
    static let comparisonSeed: UInt64 = 0x5EED

    /// Compares several candidate army compositions against the same defender.
    ///
    /// This is what the Army General uses to answer "what should I bring",
    /// rather than only "will this win". Every candidate is simulated with
    /// the same `iterations` and from the same `seed`, so a comparison can
    /// be audited: run it again with the same inputs and every figure
    /// repeats. Ties in win probability keep the order the candidates were
    /// given.
    static func compareCompositions(candidates: [Army],
                                    defender: Army,
                                    stance: CombatStance,
                                    iterations: Int = 400,
                                    seed: UInt64 = comparisonSeed) -> [(army: Army, result: SimulationResult)] {
        candidates.enumerated().map { index, candidate in
            (index: index, army: candidate,
             result: run(attacker: candidate, defender: defender,
                         stance: stance, iterations: iterations, seed: seed))
        }
        .sorted {
            if $0.result.winProbability != $1.result.winProbability {
                return $0.result.winProbability > $1.result.winProbability
            }
            return $0.index < $1.index
        }
        .map { (army: $0.army, result: $0.result) }
    }
}
