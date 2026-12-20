import Testing
import Foundation
import CoreGraphics
@testable import War_Cabinet_Mobile

// MARK: - Catalogue integrity

/// The catalogue is the foundation every calculation stands on, so it is checked
/// exhaustively rather than sampled.
struct CatalogueTests {

    private var catalogue: UnitCatalogue { .shared }

    @Test func catalogueLoads() {
        #expect(catalogue.loadError == nil, "Catalogue failed to load: \(catalogue.loadError ?? "")")
        #expect(!catalogue.records.isEmpty)
    }

    @Test func catalogueHasEveryCategory() {
        for category in UnitCategory.allCases {
            let count = catalogue.records(in: category).count
            #expect(count > 0, "No records in category \(category.rawValue)")
        }
    }

    @Test func catalogueCoversTheFullUnitList() {
        // The published unit roster, as agreed with the C# side in
        // shared/unit-catalogue.txt. A unit missing here means a recommendation
        // the app cannot make, and a name the catalogue does not know is one it
        // can never resolve.
        let expected: Set<String> = [
            "Commandos", "Infantry", "Marines", "Mechanized Infantry",
            "Militia", "Motorized Infantry", "Sniper", "Anti Air",
            "Anti Tank", "Artillery", "SP Anti Air", "SP Artillery",
            "Amphibious Tank", "Armored Car", "Flame Tank", "Heavy Tank",
            "Light Tank", "Medium Tank", "Tank Destroyer", "Attack Bomber",
            "Interceptor", "Naval Bomber", "Strategic Bomber", "Tactical Bomber",
            "Aircraft Carrier", "Battleship", "Cruiser", "Destroyer",
            "Submarine", "Transport Ship", "Flying Bomb", "Nuclear Bomber",
            "Nuclear Rocket", "Railroad Gun", "Rocket", "Rocket Artillery",
            "Rocket Fighter", "SP Rocket Artillery",
        ]
        #expect(Set(catalogue.unitNames) == expected,
                "Roster differs: \(Set(catalogue.unitNames).symmetricDifference(expected))")
    }

    @Test func everyUnitResolvesForEveryLevelAndDoctrine() {
        var checked = 0
        var failures: [String] = []

        for unit in catalogue.unitNames {
            for level in catalogue.describedLevels(of: unit) {
                for doctrine in Doctrine.allCases {
                    switch catalogue.resolve(unit: unit, level: level, doctrine: doctrine) {
                    case .found(let record):
                        if record.hitpoints <= 0 {
                            failures.append("\(unit) L\(level) \(doctrine) has no hitpoints")
                        }
                        checked += 1
                    case .unknownUnit(let name):
                        failures.append("unknown unit \(name)")
                    case .levelNotPublished(let name, _):
                        failures.append("level missing \(name) L\(level)")
                    }
                }
            }
        }

        #expect(failures.isEmpty, "Resolution failures: \(failures.prefix(5))")
        #expect(checked > 600, "Expected a large resolved set, got \(checked)")
    }

    @Test func alliesRecordsAreMarkedObserved() {
        for unit in catalogue.unitNames {
            for level in catalogue.describedLevels(of: unit) {
                guard let record = catalogue.resolve(unit: unit, level: level, doctrine: .allies).record else {
                    Issue.record("Missing Allies record for \(unit) L\(level)")
                    continue
                }
                #expect(record.provenance == .observed,
                        "\(unit) L\(level) Allies should be observed, was \(record.provenance)")
            }
        }
    }

    @Test func derivedDoctrinesAreNeverMarkedObserved() {
        for doctrine in [Doctrine.axis, .comintern, .panAsian] {
            for unit in catalogue.unitNames {
                for level in catalogue.describedLevels(of: unit) {
                    guard let record = catalogue.resolve(unit: unit, level: level, doctrine: doctrine).record else { continue }
                    #expect(record.provenance == .estimated,
                            "\(unit) L\(level) \(doctrine) must be estimated, was \(record.provenance)")
                }
            }
        }
    }

    @Test func everyRecordHasCombatValues() {
        for record in catalogue.records {
            let total = ArmorClass.allCases.reduce(0.0) { $0 + record.combat[$1].attack }
            #expect(total > 0, "\(record.genericName) L\(record.level) has no attack at all")
        }
    }

    @Test func hitpointsIncreaseWithLevel() {
        for unit in catalogue.unitNames {
            let levels = catalogue.describedLevels(of: unit)
            guard levels.count > 1 else { continue }
            let records = levels.compactMap {
                catalogue.resolve(unit: unit, level: $0, doctrine: .allies).record
            }
            guard records.count == levels.count else { continue }
            for index in 1..<records.count {
                #expect(
                    records[index].hitpoints >= records[index - 1].hitpoints,
                    "\(unit): level \(records[index].level) has fewer hitpoints than \(records[index - 1].level)"
                )
            }
        }
    }

    @Test func productionCostsNonNegative() {
        for record in catalogue.records {
            for (_, cost) in record.production.costs {
                #expect(cost >= 0, "\(record.genericName) has a negative cost")
            }
            #expect(record.production.minTimeInSeconds >= 0)
        }
    }

    @Test func unknownUnitIsReportedNotInvented() {
        let lookup = catalogue.resolve(unit: "Nonexistent Tank", level: 1, doctrine: .allies)
        if case .unknownUnit(let name) = lookup {
            #expect(name == "Nonexistent Tank")
        } else {
            Issue.record("An unknown unit must never resolve to a record")
        }
    }

    @Test func unpublishedLevelIsReportedNotInterpolated() {
        let lookup = catalogue.resolve(unit: "Infantry", level: 99, doctrine: .allies)
        if case .levelNotPublished = lookup {
            // Correct: the catalogue refuses rather than guessing a level.
        } else {
            Issue.record("An unpublished level must never resolve to a record")
        }
    }

    @Test func doctrineModifiersApplyToAllFour() {
        // Axis and Pan-Asian move Infantry hitpoints or terrain, Comintern
        // moves its production time and terrain. Which figure a doctrine moves
        // is the wiki's business; that the table reaches the catalogue for all
        // four, and that Allies — the transcribed base — is left exactly as it
        // is, is what this checks.
        func figures(_ record: UnitRecord) -> String {
            var parts = [
                "hitpoints=\(record.hitpoints)",
                "damage=\(record.averageDamage)",
                "seconds=\(record.production.minTimeInSeconds)",
            ]
            for resource in ResourceType.allCases {
                parts.append("cost \(resource.rawValue)=\(record.production.cost(resource))")
            }
            for armor in ArmorClass.allCases {
                parts.append("armor \(armor.rawValue)=\(record.combat.attack(against: armor))/\(record.combat.defense(against: armor))")
            }
            for terrain in Terrain.allCases.sorted(by: { $0.rawValue < $1.rawValue }) {
                parts.append("terrain \(terrain.rawValue)=\(record.terrain[terrain].map { "\($0)" } ?? "none")")
            }
            return parts.joined(separator: "|")
        }

        for doctrine in Doctrine.allCases {
            guard let base = catalogue.resolve(unit: "Infantry", level: 3, doctrine: .allies).record,
                  let variant = catalogue.resolve(unit: "Infantry", level: 3, doctrine: doctrine).record else {
                Issue.record("Could not resolve Infantry L3 for \(doctrine)")
                continue
            }
            if doctrine == .allies {
                #expect(figures(variant) == figures(base))
            } else {
                #expect(figures(variant) != figures(base),
                        "\(doctrine) left Infantry L3 unchanged")
            }
        }
    }

    @Test func categoryLookupWorks() {
        #expect(catalogue.categoryOf("Infantry") == .infantry)
        #expect(catalogue.categoryOf("Heavy Tank") == .tanks)
        #expect(catalogue.categoryOf("Battleship") == .naval)
        #expect(catalogue.categoryOf("Interceptor") == .aircraft)
        #expect(catalogue.categoryOf("Not A Unit") == nil)
    }

    @Test func unitNamesByCategoryAreNonEmpty() {
        for category in UnitCategory.allCases {
            #expect(!catalogue.unitNames(in: category).isEmpty,
                    "\(category.rawValue) has no units listed")
        }
    }
}

// MARK: - Combat maths

struct CombatEngineTests {

    private func makeArmy(_ units: [(String, Int, Int)], doctrine: Doctrine = .allies,
                          terrain: Terrain = .plains, core: Bool = false,
                          fortification: Double = 0) -> Army {
        var army = Army(name: "Test", doctrine: doctrine, units: [], terrain: terrain,
                        inCoreProvince: core, fortificationReduction: fortification)
        army.units = units.map { ArmyUnit(unit: $0.0, level: $0.1, count: $0.2) }
        return army
    }

    @Test func rulesVersionIsRecorded() {
        #expect(!CombatEngine.rulesVersion.isEmpty)
    }

    @Test func identicalArmiesProduceAResult() {
        let army = makeArmy([("Infantry", 3, 10)])
        let result = CombatEngine.resolve(attacker: army, defender: army, stance: .mutual, seed: 42)
        #expect(result.exchangeCount > 0)
        #expect(result.rounds.count == result.exchangeCount)
    }

    @Test func determinismHoldsForTheSameSeed() {
        let attacker = makeArmy([("Infantry", 3, 12)])
        let defender = makeArmy([("Militia", 2, 8)])
        let a = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 7)
        let b = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 7)

        #expect(a.exchangeCount == b.exchangeCount)
        #expect(a.attackerAfter.counts == b.attackerAfter.counts)
        #expect(a.defenderAfter.counts == b.defenderAfter.counts)
    }

    @Test func differentSeedsCanProduceDifferentOutcomes() {
        // The ±20% roll is 40% wide, so at over twenty seeds an even fight
        // must not produce identical outcomes every time.
        let attacker = makeArmy([("Infantry", 3, 10)])
        let defender = makeArmy([("Infantry", 3, 10)])

        var outcomes = Set<String>()
        for seed in UInt64(1)...20 {
            let result = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: seed)
            outcomes.insert("\(result.attackerAfter.totalUnits)-\(result.defenderAfter.totalUnits)-\(result.exchangeCount)")
        }
        #expect(outcomes.count > 1, "The ±20% roll should produce varied outcomes across seeds")
    }

    @Test func overwhelmingForceWins() {
        let attacker = makeArmy([("Heavy Tank", 4, 40)])
        let defender = makeArmy([("Militia", 1, 2)])

        var wins = 0
        for seed in UInt64(1)...10 {
            if CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: seed).attackerWon {
                wins += 1
            }
        }
        #expect(wins >= 9, "40 heavy tanks should beat 2 militia almost always")
    }

    @Test func hopelessAttackLoses() {
        let attacker = makeArmy([("Militia", 1, 2)])
        let defender = makeArmy([("Heavy Tank", 4, 40)])

        var losses = 0
        for seed in UInt64(1)...10 {
            let result = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: seed)
            if !result.attackerWon { losses += 1 }
        }
        #expect(losses >= 9, "2 militia should lose to 40 heavy tanks")
    }

    @Test func fortificationReducesDamageTaken() {
        let attacker = makeArmy([("Infantry", 4, 20)])
        let openDefender = makeArmy([("Infantry", 3, 10)])
        let fortifiedDefender = makeArmy([("Infantry", 3, 10)], fortification: 0.5)

        var openLosses = 0
        var fortifiedLosses = 0
        for seed in UInt64(1)...40 {
            let open = CombatEngine.resolve(
                attacker: attacker, defender: openDefender, stance: .attackerOnly, seed: seed
            )
            openLosses += open.defenderBefore.totalUnits - open.defenderAfter.totalUnits

            let fortified = CombatEngine.resolve(
                attacker: attacker, defender: fortifiedDefender, stance: .attackerOnly, seed: seed
            )
            fortifiedLosses += fortified.defenderBefore.totalUnits - fortified.defenderAfter.totalUnits
        }
        #expect(fortifiedLosses <= openLosses,
                "A fortified defender should not lose more than one in the open")
    }

    @Test func coreProvinceRaisesDamagePotential() {
        let plain = makeArmy([("Infantry", 4, 10)], core: false)
        let core = makeArmy([("Infantry", 4, 10)], core: true)

        let plainPotential = DamageCalculator.potential(for: plain)
        let corePotential = DamageCalculator.potential(for: core)

        #expect(corePotential.attack(against: .unarmored) > plainPotential.attack(against: .unarmored),
                "Core province grants +15% damage potential")
    }

    @Test func healthEfficiencyCurveMatchesTheRules() {
        // The wiki: 100% at full health, falling linearly to 20% near zero.
        #expect(abs(DamageCalculator.healthEfficiency(1.0) - 1.0) < 0.0001)
        #expect(abs(DamageCalculator.healthEfficiency(0.0) - 0.2) < 0.0001)
        #expect(abs(DamageCalculator.healthEfficiency(0.5) - 0.6) < 0.0001)
    }

    @Test func tenUnitRuleReducesEfficiency() {
        // An army of 30 identical units cannot bring more than 10 to bear.
        let big = makeArmy([("Infantry", 3, 30)])
        let small = makeArmy([("Infantry", 3, 10)])

        let bigPotential = DamageCalculator.potential(for: big)
        let smallPotential = DamageCalculator.potential(for: small)

        #expect((bigPotential.attackEfficiency[.unarmored] ?? 0) < 0.5,
                "30 identical units should be well below full efficiency against unarmored")
        #expect(abs((smallPotential.attackEfficiency[.unarmored] ?? 0) - 1.0) < 0.0001,
                "10 units should be at full efficiency")
    }

    @Test func mixedCompositionBeatsUniformAtScale() {
        // The wiki's stated reason for mixing: fewer wasted damage values.
        let uniform = makeArmy([("Infantry", 3, 30)])
        let mixed = makeArmy([
            ("Infantry", 3, 10),
            ("Light Tank", 3, 10),
            ("Anti Tank", 3, 10),
        ])

        let uniformEfficiency = DamageCalculator.potential(for: uniform).attackEfficiency[.unarmored] ?? 0
        let mixedEfficiency = DamageCalculator.potential(for: mixed).attackEfficiency[.unarmored] ?? 0

        #expect(mixedEfficiency > uniformEfficiency,
                "Mixing unit types should raise efficiency against unarmored")
    }

    @Test func airPatrolHalvesDamageAndUses15MinuteIntervals() {
        #expect(CombatStance.airPatrol.damageMultiplier == 0.5)
        #expect(CombatStance.airPatrol.intervalMinutes == 15)
        #expect(CombatStance.mutual.intervalMinutes == 30)
        #expect(CombatStance.mutual.damageMultiplier == 1.0)
    }

    @Test func compositionSharesSumToOne() {
        let army = makeArmy([("Infantry", 3, 10), ("Light Tank", 3, 10), ("Heavy Tank", 3, 5)])
        let state = CombatEngine.initialState(for: army)
        let composition = CombatEngine.composition(of: state, army: army)
        let total = composition.values.reduce(0, +)
        #expect(abs(total - 1.0) < 0.0001)
        #expect(composition.keys.contains(.unarmored))
        #expect(composition.keys.contains(.lightArmor))
        #expect(composition.keys.contains(.heavyArmor))
    }

    @Test func destroyedArmiesReportZeroUnits() {
        let attacker = makeArmy([("Heavy Tank", 4, 50)])
        let defender = makeArmy([("Militia", 1, 1)])
        let result = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 3)
        #expect(result.defenderAfter.isDestroyed)
    }

    @Test func battleDurationFollowsInterval() {
        let attacker = makeArmy([("Infantry", 3, 10)])
        let defender = makeArmy([("Infantry", 3, 10)])
        let mutual = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 11)
        #expect(mutual.durationMinutes == Double(mutual.exchangeCount) * 30)
    }

    @Test func initialStateReflectsCountsAndHealth() {
        var army = makeArmy([("Infantry", 2, 5)])
        army.units[0].healthFraction = 0.5
        let state = CombatEngine.initialState(for: army)
        #expect(state.counts == [5])
        #expect(state.maxHitpoints[0] == 20 * 5)
        #expect(state.hitpoints[0] == 20 * 5 * 0.5)
    }

    @Test func seededRandomStaysInRange() {
        var random = SeededRandom(seed: 12345)
        for _ in 0..<500 {
            let value = random.unit()
            #expect(value >= 0 && value < 1)
        }
    }

    @Test func seededRandomIsReproducible() {
        var a = SeededRandom(seed: 777)
        var b = SeededRandom(seed: 777)
        for _ in 0..<50 {
            #expect(a.next() == b.next())
        }
    }

    @Test func zeroSeedDoesNotStick() {
        var random = SeededRandom(seed: 0)
        let first = random.next()
        let second = random.next()
        #expect(first != 0)
        #expect(first != second)
    }
}

// MARK: - Simulation

struct SimulationTests {

    private func army(_ units: [(String, Int, Int)], name: String = "T") -> Army {
        var army = Army(name: name, doctrine: .allies, units: [])
        army.units = units.map { ArmyUnit(unit: $0.0, level: $0.1, count: $0.2) }
        return army
    }

    @Test func probabilitiesAreCoherent() {
        let result = CombatSimulator.run(
            attacker: army([("Infantry", 3, 20)]),
            defender: army([("Infantry", 3, 10)]),
            stance: .mutual,
            iterations: 100
        )
        #expect(result.iterations == 100)
        let total = result.winProbability + result.lossProbability + result.drawProbability
        #expect(abs(total - 1.0) < 0.01, "Probabilities should sum to 1, got \(total)")
        #expect(result.winProbability >= 0 && result.winProbability <= 1)
    }

    @Test func simulationIsReproducible() {
        let attacker = army([("Infantry", 3, 15)])
        let defender = army([("Militia", 2, 10)])
        let a = CombatSimulator.run(attacker: attacker, defender: defender, stance: .mutual, iterations: 50, seed: 99)
        let b = CombatSimulator.run(attacker: attacker, defender: defender, stance: .mutual, iterations: 50, seed: 99)
        #expect(a.attackerWins == b.attackerWins)
        #expect(a.defenderWins == b.defenderWins)
    }

    @Test func strongerArmyWinsMoreOften() {
        let strong = CombatSimulator.run(
            attacker: army([("Heavy Tank", 4, 30)]),
            defender: army([("Infantry", 1, 5)]),
            stance: .mutual,
            iterations: 100
        )
        #expect(strong.winProbability > 0.9)
    }

    @Test func weakerArmyLosesMoreOften() {
        let weak = CombatSimulator.run(
            attacker: army([("Militia", 1, 3)]),
            defender: army([("Heavy Tank", 4, 30)]),
            stance: .mutual,
            iterations: 100
        )
        #expect(weak.winProbability < 0.1)
    }

    @Test func lossBandBracketsTheMean() {
        let result = CombatSimulator.run(
            attacker: army([("Infantry", 3, 20)]),
            defender: army([("Infantry", 3, 20)]),
            stance: .mutual,
            iterations: 120
        )
        #expect(result.attackerLossLow <= result.attackerLossHigh)
    }

    @Test func verdictNeverClaimsCertainty() {
        let result = CombatSimulator.run(
            attacker: army([("Heavy Tank", 4, 50)]),
            defender: army([("Militia", 1, 1)]),
            stance: .mutual,
            iterations: 50
        )
        #expect(!result.verdict.lowercased().contains("guarantee"))
        #expect(!result.certaintyNote.lowercased().contains("guaranteed win"))
        #expect(!result.certaintyNote.isEmpty)
    }

    @Test func iterationBudgetRespectsThermalState() {
        let unlimited = CombatSimulator.iterationBudget(requested: 5000, respectThermalState: false)
        #expect(unlimited == 5000)

        let respected = CombatSimulator.iterationBudget(requested: 5000, respectThermalState: true)
        #expect(respected >= 100)
        #expect(respected <= 5000)
    }

    @Test func compositionComparisonRanksByWinProbability() {
        let defender = army([("Infantry", 2, 10)])
        let weak = army([("Militia", 1, 5)])
        let strong = army([("Heavy Tank", 4, 20)])

        let ranked = CombatSimulator.compareCompositions(
            candidates: [weak, strong],
            defender: defender,
            stance: .mutual,
            iterations: 60
        )
        #expect(ranked.first?.result.winProbability ?? 0 >= ranked.last?.result.winProbability ?? 0)
    }

    @Test func comparisonIsRerunnableFromTheSameSeed() {
        let defender = army([("Infantry", 2, 10)])
        let candidates = [army([("Militia", 1, 5)]), army([("Heavy Tank", 4, 20)])]

        let first = CombatSimulator.compareCompositions(
            candidates: candidates, defender: defender, stance: .mutual, iterations: 60, seed: 4242
        )
        let second = CombatSimulator.compareCompositions(
            candidates: candidates, defender: defender, stance: .mutual, iterations: 60, seed: 4242
        )

        #expect(first.count == 2)
        #expect(first.map(\.result.winProbability) == second.map(\.result.winProbability))
        #expect(first.map(\.result.attackerLossLow) == second.map(\.result.attackerLossLow))
        #expect(first.map(\.result.attackerLossHigh) == second.map(\.result.attackerLossHigh))
        #expect(first.map(\.result.expectedAttackerSurvivors) == second.map(\.result.expectedAttackerSurvivors))
        #expect(first.map(\.result.iterations) == second.map(\.result.iterations))
    }

    @Test func comparisonUsesTheDefaultSeedWhenNoneIsGiven() {
        let defender = army([("Infantry", 2, 10)])
        let candidate = army([("Heavy Tank", 4, 20)])

        let defaulted = CombatSimulator.compareCompositions(
            candidates: [candidate], defender: defender, stance: .mutual, iterations: 40
        )
        let explicit = CombatSimulator.compareCompositions(
            candidates: [candidate], defender: defender, stance: .mutual, iterations: 40,
            seed: CombatSimulator.comparisonSeed
        )

        #expect(CombatSimulator.comparisonSeed == 0x5EED)
        #expect(defaulted.first?.result.winProbability == explicit.first?.result.winProbability)
    }

    @Test func comparisonRunsEveryCandidateAtTheSameBudget() {
        let ranked = CombatSimulator.compareCompositions(
            candidates: [army([("Militia", 1, 5)]), army([("Heavy Tank", 4, 20)])],
            defender: army([("Infantry", 2, 10)]),
            stance: .mutual,
            iterations: 50
        )
        #expect(ranked.count == 2)
        for entry in ranked {
            #expect(entry.result.iterations == 50)
        }
    }

    @Test func comparisonReportsLossBandAndSurvivorsForEach() {
        let defender = army([("Infantry", 2, 10)])
        let candidates = [army([("Militia", 1, 5)]), army([("Heavy Tank", 4, 20)])]

        let ranked = CombatSimulator.compareCompositions(
            candidates: candidates, defender: defender, stance: .mutual, iterations: 40
        )
        #expect(ranked.count == 2)
        for entry in ranked {
            #expect(entry.result.attackerLossLow <= entry.result.attackerLossHigh)
            #expect(entry.result.expectedAttackerSurvivors >= 0)
            #expect(entry.result.expectedAttackerSurvivors <= Double(entry.army.totalUnits))
            #expect(entry.result.expectedDefenderSurvivors >= 0)
            #expect(entry.result.expectedDefenderSurvivors <= Double(defender.totalUnits))
            #expect(entry.result.winProbability >= 0 && entry.result.winProbability <= 1)
        }
    }

    @Test func comparisonRanksTheStrongerCompositionFirst() {
        let defender = army([("Infantry", 2, 10)])
        let weak = army([("Militia", 1, 5)])
        let strong = army([("Heavy Tank", 4, 20)])

        let ranked = CombatSimulator.compareCompositions(
            candidates: [weak, strong], defender: defender, stance: .mutual, iterations: 60
        )
        #expect(ranked.first?.army == strong)
        #expect(ranked.first?.result.winProbability ?? 0 > ranked.last?.result.winProbability ?? 1)
    }

    @Test func comparisonKeepsTheGivenOrderOnATie() {
        let defender = army([("Infantry", 2, 10)])
        let first = army([("Heavy Tank", 4, 20)], name: "First")
        let second = army([("Heavy Tank", 4, 20)], name: "Second")

        let ranked = CombatSimulator.compareCompositions(
            candidates: [first, second], defender: defender, stance: .mutual, iterations: 40
        )
        #expect(ranked.map(\.army.name) == ["First", "Second"])
    }
}

// MARK: - Panel classification

struct PanelClassifierTests {

    private func text(_ strings: [String]) -> [RecognisedText] {
        strings.enumerated().map { index, value in
            RecognisedText(
                text: value,
                boundingBox: CGRect(x: 0, y: Double(index) * 0.05, width: 1, height: 0.05),
                confidence: 0.9
            )
        }
    }

    @Test func recognisesResourceBar() {
        let classification = PanelClassifier.classify(text(["Food", "Goods", "Metal", "Oil", "Rare Materials", "Manpower"]))
        #expect(classification.kind == .resourceBar)
    }

    @Test func recognisesArmyInfo() {
        let classification = PanelClassifier.classify(text([
            "Damage Potential", "Damage Efficiency", "Protection", "Vs Unarmored", "Vs Heavy Armor",
        ]))
        #expect(classification.kind == .armyInfo)
    }

    @Test func recognisesEspionage() {
        let classification = PanelClassifier.classify(text([
            "Espionage", "Spies", "Agents", "Report",
        ]))
        #expect(classification.kind == .espionageReport)
    }

    @Test func recognisesDiplomacy() {
        let classification = PanelClassifier.classify(text([
            "Diplomacy", "Coalition", "Right of Way", "Shared Intelligence",
        ]))
        #expect(classification.kind == .diplomacy)
    }

    @Test func recognisesResearch() {
        let classification = PanelClassifier.classify(text([
            "Research", "Technology", "Blueprint", "Day of Availability",
        ]))
        #expect(classification.kind == .researchTree)
    }

    @Test func recognisesMarket() {
        let classification = PanelClassifier.classify(text([
            "Market", "Offer", "Sell", "Buy", "Price",
        ]))
        #expect(classification.kind == .market)
    }

    @Test func unrecognisedContentIsUnknown() {
        let classification = PanelClassifier.classify(text(["hello world", "nothing relevant here"]))
        #expect(classification.kind == .unknown)
    }

    @Test func emptyTextIsUnknown() {
        #expect(PanelClassifier.classify([]).kind == .unknown)
    }

    @Test func allPanelKindsHaveAHint() {
        for kind in PanelKind.allCases {
            #expect(!kind.captureHint.isEmpty, "\(kind.rawValue) has no capture hint")
        }
    }

    @Test func ambiguityIsFlaggedWhenClose() {
        // Terms from two panels in roughly equal measure should be flagged.
        let classification = PanelClassifier.classify(text([
            "Research", "Technology", "Day of Availability", "Morale", "Province",
        ]))
        if classification.isAmbiguous {
            #expect(classification.runnerUp != nil, "An ambiguous call must name its runner-up")
        }
    }

    @Test func classificationIsDeterministic() {
        let tokens = text(["Food", "Goods", "Metal"])
        let first = PanelClassifier.classify(tokens)
        let second = PanelClassifier.classify(tokens)
        #expect(first.kind == second.kind)
        #expect(first.score == second.score)
    }
}

// MARK: - Extraction

struct ExtractionTests {

    private func text(_ strings: [String]) -> [RecognisedText] {
        strings.enumerated().map { index, value in
            RecognisedText(
                text: value,
                boundingBox: CGRect(x: 0, y: 1.0 - Double(index) * 0.05, width: 1, height: 0.05),
                confidence: 0.9
            )
        }
    }

    @Test func compactNumbersParse() {
        #expect(PanelExtractor.parseCompactNumber("12") == 12)
        #expect(PanelExtractor.parseCompactNumber("1.2k") == 1200)
        #expect(PanelExtractor.parseCompactNumber("2.5k") == 2500)
        #expect(PanelExtractor.parseCompactNumber("1,200") == 1200)
        #expect(PanelExtractor.parseCompactNumber("1.5M") == 1_500_000)
        #expect(PanelExtractor.parseCompactNumber("abc") == nil)
        #expect(PanelExtractor.parseCompactNumber("") == nil)
    }

    @Test func integersExtract() {
        #expect(PanelExtractor.extractIntegers(from: "12 units") == [12])
        #expect(PanelExtractor.extractIntegers(from: "L2 8") == [2, 8])
        #expect(PanelExtractor.extractIntegers(from: "none") == [])
    }

    @Test func percentagesExtract() {
        #expect(PanelExtractor.firstPercentage(in: "62%") == 62)
        #expect(PanelExtractor.firstPercentage(in: "100 %") == 100)
        #expect(PanelExtractor.firstPercentage(in: "62") == nil, "A number without % is not a percentage")
    }

    @Test func durationsParse() {
        #expect(PanelExtractor.parseDurationIn(text: "2h 30m") == 9000)
        #expect(PanelExtractor.parseDurationIn(text: "45m") == 2700)
        #expect(PanelExtractor.parseDurationIn(text: "1d") == 86_400)
        #expect(PanelExtractor.parseDurationIn(text: "nothing") == nil)
    }

    @Test func resourceBarProducesEconomy() {
        let result = PanelExtractor.extract(
            from: text(["Food", "1.2k", "Goods", "800", "Metal", "500"]),
            panel: .resourceBar,
            doctrine: .allies
        )
        #expect(result.economy != nil)
        #expect(result.economy?.stock(.food) == 1200)
        #expect(result.economy?.stock(.goods) == 800)
        #expect(result.economy?.provenance == .observed)
    }

    @Test func resourceBarWithoutFiguresRecordsNothing() {
        let result = PanelExtractor.extract(
            from: text(["Food", "Goods"]),
            panel: .resourceBar,
            doctrine: .allies
        )
        #expect(result.economy == nil)
        #expect(!result.unreadableFields.isEmpty)
    }

    @Test func provinceRequiresMorale() {
        let withMorale = PanelExtractor.extract(
            from: text(["Bavaria", "Morale", "62%"]),
            panel: .province,
            doctrine: .allies
        )
        #expect(withMorale.provinces.count == 1)
        #expect(withMorale.provinces.first?.morale == 62)

        let withoutMorale = PanelExtractor.extract(
            from: text(["Bavaria", "Some text"]),
            panel: .province,
            doctrine: .allies
        )
        #expect(withoutMorale.provinces.isEmpty, "A province without morale must not be invented")
        #expect(!withoutMorale.unreadableFields.isEmpty)
    }

    @Test func armyUnitsExtractWithCounts() {
        let result = PanelExtractor.extract(
            from: text(["Infantry", "12", "Light Tank", "8"]),
            panel: .armyComposition,
            doctrine: .allies
        )
        #expect(result.armies.count == 1)
        let units = result.armies.first?.units ?? []
        #expect(units.count == 2)
        #expect(units.contains { $0.unit == "Infantry" && $0.count == 12 })
        #expect(units.contains { $0.unit == "Light Tank" && $0.count == 8 })
    }

    @Test func armyWithoutCountsRecordsNothing() {
        let result = PanelExtractor.extract(
            from: text(["Infantry", "Light Tank"]),
            panel: .armyComposition,
            doctrine: .allies
        )
        #expect(result.armies.isEmpty, "Units without counts must not be invented")
    }

    @Test func mapFramesRecordNothingAndSayWhy() {
        let result = PanelExtractor.extract(
            from: text(["Bavaria", "North Sea", "42"]),
            panel: .mainMap,
            doctrine: .allies
        )
        #expect(result.isEmpty)
        #expect(!result.unreadableFields.isEmpty,
                "Map frames must explain that decorative labels are not records")
    }

    @Test func unextractedPanelsSaySo() {
        let result = PanelExtractor.extract(
            from: text(["Research", "Technology"]),
            panel: .researchTree,
            doctrine: .allies
        )
        #expect(result.isEmpty)
        #expect(!result.unreadableFields.isEmpty)
    }

    @Test func espionageReportIsConfirmed() {
        let result = PanelExtractor.extract(
            from: text(["Espionage report", "Reveals all armies of the target country in adjacent provinces"]),
            panel: .espionageReport,
            doctrine: .allies
        )
        #expect(result.intel.count == 1)
        #expect(result.intel.first?.isConfirmed == true)
        #expect(result.intel.first?.source == .espionageReport)
    }

    @Test func extractionRecordsProvenanceAsObserved() {
        let result = PanelExtractor.extract(
            from: text(["Food", "1.2k"]),
            panel: .resourceBar,
            doctrine: .allies
        )
        #expect(result.economy?.provenance == .observed)
    }

    @Test func recordCountIsAccurate() {
        let result = PanelExtractor.extract(
            from: text(["Food", "1.2k"]),
            panel: .resourceBar,
            doctrine: .allies
        )
        #expect(result.recordCount == 1)
    }

    // MARK: Research tree and diplomacy list

    @Test func researchEntryRecordsUnitLevelDayAndCost() {
        let result = PanelExtractor.extract(
            from: text(["Infantry", "Level 3", "Day of availability 12", "f1200,o800"]),
            panel: .researchTree,
            doctrine: .allies
        )
        #expect(result.research.count == 1)
        let entry = result.research.first
        #expect(entry?.unit == "Infantry")
        #expect(entry?.level == 3)
        #expect(entry?.dayOfAvailability == 12)
        #expect(entry?.cost[.food] == 1200)
        #expect(entry?.cost[.oil] == 800)
        #expect(entry?.provenance == .observed)
        #expect(result.recordCount == 1)
    }

    @Test func researchEntriesSeparateAtTheNextUnitName() {
        let result = PanelExtractor.extract(
            from: text([
                "Infantry", "Level 3", "Day of availability 12", "f1200",
                "Light Tank", "Level 2", "Day of availability 8", "m900",
            ]),
            panel: .researchTree,
            doctrine: .allies
        )
        #expect(result.research.count == 2)
        #expect(result.research.contains { $0.unit == "Infantry" && $0.level == 3 && $0.dayOfAvailability == 12 && $0.cost[.food] == 1200 })
        #expect(result.research.contains { $0.unit == "Light Tank" && $0.level == 2 && $0.dayOfAvailability == 8 && $0.cost[.metal] == 900 })
    }

    @Test func researchEntryWithoutADayIsNotGuessed() {
        let result = PanelExtractor.extract(
            from: text(["Infantry", "Level 3", "f1200,o800"]),
            panel: .researchTree,
            doctrine: .allies
        )
        #expect(result.research.isEmpty, "An entry without its day of availability must not be recorded")
        #expect(result.unreadableFields.contains { $0.contains("Infantry") && $0.contains("day of availability") })
    }

    @Test func researchEntryWithoutACostIsNotGuessed() {
        let result = PanelExtractor.extract(
            from: text(["Infantry", "Level 3", "Day of availability 12"]),
            panel: .researchTree,
            doctrine: .allies
        )
        #expect(result.research.isEmpty, "An entry without its cost must not be recorded")
        #expect(result.unreadableFields.contains { $0.contains("Infantry") && $0.contains("cost") })
    }

    @Test func researchTreeWithNoUnitRecordsNothingAndSaysWhy() {
        let result = PanelExtractor.extract(
            from: text(["Level 3", "Day of availability 12", "f1200,o800"]),
            panel: .researchTree,
            doctrine: .allies
        )
        #expect(result.research.isEmpty)
        #expect(!result.unreadableFields.isEmpty)
    }

    @Test func diplomacyRecordsEachNationsRelation() {
        let result = PanelExtractor.extract(
            from: text(["Germany", "War", "France", "Coalition", "Italy", "Shared Intelligence"]),
            panel: .diplomacy,
            doctrine: .allies
        )
        #expect(result.diplomacy.count == 3)
        #expect(result.diplomacy.contains { $0.nation == "Germany" && $0.relation == .war && $0.provenance == .observed })
        #expect(result.diplomacy.contains { $0.nation == "France" && $0.relation == .coalition })
        #expect(result.diplomacy.contains { $0.nation == "Italy" && $0.relation == .sharedIntelligence })
        #expect(result.recordCount == 3)
    }

    @Test func diplomacyRelationWithoutANationIsReportedNotGuessed() {
        let result = PanelExtractor.extract(
            from: text(["War"]),
            panel: .diplomacy,
            doctrine: .allies
        )
        #expect(result.diplomacy.isEmpty, "A relation with no nation before it must not be recorded")
        #expect(!result.unreadableFields.isEmpty)
    }

    @Test func diplomacyWithNoRelationsRecordsNothing() {
        let result = PanelExtractor.extract(
            from: text(["Germany", "France", "Italy"]),
            panel: .diplomacy,
            doctrine: .allies
        )
        #expect(result.diplomacy.isEmpty)
        #expect(!result.unreadableFields.isEmpty)
    }

    // MARK: Market panel

    @Test func marketOfferRecordsResourceQuantityPriceAndDirection() {
        let result = PanelExtractor.extract(
            from: text(["Food", "10,000", "1,200", "Buy"]),
            panel: .market,
            doctrine: .allies
        )
        #expect(result.market.count == 1)
        let offer = result.market.first
        #expect(offer?.resource == .food)
        #expect(offer?.quantity == 10_000)
        #expect(offer?.price == 1_200)
        #expect(offer?.direction == .buy)
        #expect(offer?.provenance == .observed)
        #expect(result.recordCount == 1)
        #expect(result.unreadableFields.isEmpty)
    }

    @Test func marketOffersSeparateAtTheNextResourceName() {
        let result = PanelExtractor.extract(
            from: text([
                "Food", "10,000", "1,200", "Buy",
                "Metal", "5,000", "900", "Sell",
            ]),
            panel: .market,
            doctrine: .allies
        )
        #expect(result.market.count == 2)
        #expect(result.market.contains { $0.resource == .food && $0.quantity == 10_000 && $0.price == 1_200 && $0.direction == .buy })
        #expect(result.market.contains { $0.resource == .metal && $0.quantity == 5_000 && $0.price == 900 && $0.direction == .sell })
    }

    @Test func marketOfferWithoutAPriceIsReportedNotGuessed() {
        let result = PanelExtractor.extract(
            from: text(["Food", "10,000", "Buy"]),
            panel: .market,
            doctrine: .allies
        )
        #expect(result.market.isEmpty, "An offer without its price must not be recorded")
        #expect(result.unreadableFields.contains { $0.contains("Food") && $0.contains("price") })
    }

    @Test func marketOfferWithoutADirectionIsReportedNotGuessed() {
        let result = PanelExtractor.extract(
            from: text(["Food", "10,000", "1,200"]),
            panel: .market,
            doctrine: .allies
        )
        #expect(result.market.isEmpty, "An offer without its direction must not be recorded")
        #expect(result.unreadableFields.contains { $0.contains("Food") && $0.contains("direction") })
    }

    @Test func marketOfferReadsLabelledFigures() {
        let result = PanelExtractor.extract(
            from: text(["Food", "Quantity 10,000", "Price 1,200", "Sell"]),
            panel: .market,
            doctrine: .allies
        )
        #expect(result.market.count == 1)
        #expect(result.market.first?.quantity == 10_000)
        #expect(result.market.first?.price == 1_200)
        #expect(result.market.first?.direction == .sell)
    }

    @Test func marketOfferReadsInlineRowWithMoney() {
        let result = PanelExtractor.extract(
            from: text(["Sell 10,000 Food for 1,200 Money"]),
            panel: .market,
            doctrine: .allies
        )
        #expect(result.market.count == 1)
        #expect(result.market.first?.resource == .food)
        #expect(result.market.first?.quantity == 10_000)
        #expect(result.market.first?.price == 1_200)
        #expect(result.market.first?.direction == .sell)
    }

    @Test func marketWithNoOffersRecordsNothingAndSaysWhy() {
        let result = PanelExtractor.extract(
            from: text(["Market", "Offer", "Sell", "Buy", "Price"]),
            panel: .market,
            doctrine: .allies
        )
        #expect(result.market.isEmpty)
        #expect(result.isEmpty)
        #expect(!result.unreadableFields.isEmpty)
    }
}

// MARK: - Fingerprints

struct FingerprintTests {

    private func image(gray: UInt8) -> CGImage? {
        let width = 18
        let height = 16
        var pixels = [UInt8](repeating: 0, count: width * height)
        for index in pixels.indices { pixels[index] = gray }
        return CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )?.makeImage()
    }

    @Test func identicalFramesHashIdentically() {
        guard let a = image(gray: 128), let b = image(gray: 128),
              let hashA = FrameFingerprint(image: a), let hashB = FrameFingerprint(image: b) else {
            Issue.record("Could not build test images")
            return
        }
        #expect(hashA == hashB)
        #expect(hashA.distance(to: hashB) == 0)
        #expect(hashA.isSameScreen(as: hashB))
    }

    @Test func cacheSkipsRepeatedFrames() {
        var cache = FingerprintCache()
        let fingerprint = FrameFingerprint(value: 0xABCD_1234)
        let first = cache.shouldProcess(fingerprint)
        let second = cache.shouldProcess(fingerprint)
        #expect(first)
        #expect(!second, "The same frame must not be processed twice")
    }

    @Test func cacheAcceptsDifferentFrames() {
        var cache = FingerprintCache()
        let first = cache.shouldProcess(FrameFingerprint(value: 0x0000_0000))
        let second = cache.shouldProcess(FrameFingerprint(value: 0xFFFF_FFFF))
        #expect(first)
        #expect(second)
    }

    @Test func cacheResets() {
        var cache = FingerprintCache()
        let fingerprint = FrameFingerprint(value: 0x1234)
        _ = cache.shouldProcess(fingerprint)
        cache.reset()
        let afterReset = cache.shouldProcess(fingerprint)
        #expect(afterReset)
    }

    @Test func hammingDistanceIsSymmetric() {
        let a = FrameFingerprint(value: 0b1010)
        let b = FrameFingerprint(value: 0b0101)
        #expect(a.distance(to: b) == b.distance(to: a))
        #expect(a.distance(to: b) == 4)
    }

    @Test func cacheEvictsBeyondCapacity() {
        // Spread the fillers far apart so none is mistaken for another under
        // the same-screen tolerance.
        var cache = FingerprintCache(capacity: 4)
        let pattern: UInt64 = 0x0F0F_0F0F_0F0F_0F0F
        for index in 1...10 {
            _ = cache.shouldProcess(FrameFingerprint(value: UInt64(index) * pattern))
        }
        let oldest = cache.shouldProcess(FrameFingerprint(value: 0))
        // The oldest should have been evicted and can be seen again.
        #expect(oldest)
    }
}

// MARK: - Orders

struct OrderTests {

    @Test func newOrderIsPending() {
        let order = Order(
            title: "Test", department: .army, objective: "Do the thing",
            dedupeKey: "test.1"
        )
        #expect(order.status == .pending)
        #expect(order.commanderNote == nil)
        #expect(order.campaignID == nil)
    }

    @Test func confidenceIsClamped() {
        let over = Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: 5.0)
        let under = Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: -2.0)
        #expect(over.confidence == 1.0)
        #expect(under.confidence == 0.0)
    }

    @Test func confidenceBandsMap() {
        func band(_ value: Double) -> ConfidenceBand {
            Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: value).confidenceBand
        }
        #expect(band(0.2) == .low)
        #expect(band(0.55) == .moderate)
        #expect(band(0.9) == .high)
    }

    @Test func expiryIsDetected() {
        var order = Order(title: "T", department: .army, objective: "O", dedupeKey: "k")
        order.expiresAt = Date().addingTimeInterval(-60)
        #expect(order.isExpired())

        order.expiresAt = Date().addingTimeInterval(60)
        #expect(!order.isExpired())

        order.expiresAt = nil
        #expect(!order.isExpired())
    }

    @Test func durationFormatting() {
        func duration(_ minutes: Int) -> String {
            Order(title: "T", department: .army, objective: "O", dedupeKey: "k", estimatedMinutes: minutes)
                .estimatedDuration
        }
        #expect(duration(0) == "Immediate")
        #expect(duration(45) == "45m")
        #expect(duration(120) == "2h")
        #expect(duration(150) == "2h 30m")
    }

    @Test func everyStatusHasASection() {
        #expect(OrderStatus.inboxSections.count == 8)
        #expect(OrderStatus.inboxSections.contains(.pending))
        #expect(OrderStatus.inboxSections.contains(.awaitingInformation))
    }

    @Test func openAndDecidedAreExclusive() {
        for status in OrderStatus.allCases {
            #expect(!(status.isOpen && status.isDecided), "\(status.rawValue) cannot be both open and decided")
        }
    }

    @Test func departmentsAreComplete() {
        #expect(Department.allCases.count == 11)
        for department in Department.allCases {
            #expect(!department.remit.isEmpty)
            #expect(!department.symbolName.isEmpty)
            #expect(!department.shortTitle.isEmpty)
        }
        #expect(Department.intelligence.canProposeOrders == false)
        #expect(Department.army.canProposeOrders)
    }

    @Test func guidedStepCarriesExpectation() {
        let step = GuidedStep(instruction: "Tap Move", location: "Army interface", expectedResult: "A course appears")
        #expect(!step.instruction.isEmpty)
        #expect(!step.expectedResult.isEmpty)
    }

    @Test func confidenceBandExplainsItself() {
        for band in [ConfidenceBand.low, .moderate, .high] {
            #expect(!band.detail.isEmpty)
        }
    }
}

// MARK: - Cabinet

struct CabinetTests {

    private func sampleCampaign() -> Campaign {
        var campaign = Campaign(name: "Test Round")
        campaign.nation.dayOfGame = 10
        campaign.nation.doctrine = .allies
        campaign.provinces = [
            ProvinceRecord(
                name: "Bavaria", isCapital: true, isUrban: true, morale: 62,
                produces: .food, terrain: .plains, buildings: [], isOwned: true,
                provenance: .observed, observedAt: Date()
            ),
            ProvinceRecord(
                name: "Saxony", isCapital: false, isUrban: true, morale: 30,
                produces: .metal, terrain: .urban, buildings: [], isOwned: true,
                provenance: .observed, observedAt: Date()
            ),
        ]
        var army = ArmyRecord(
            name: "1st Army", owner: "Me", doctrine: .allies, isFriendly: true,
            units: [ArmyUnit(unit: "Infantry", level: 2, count: 10)],
            terrain: .plains, provinceName: nil, destination: nil, arrivalAt: nil,
            provenance: .observed, observedAt: Date()
        )
        army.provinceName = "Saxony"
        campaign.armies = [army]
        return campaign
    }

    @Test func cabinetProducesFindings() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        #expect(!briefing.findings.isEmpty)
    }

    @Test func cabinetDetectsCriticalMorale() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        let moraleFinding = briefing.findings.first {
            $0.title.contains("Saxony") && $0.title.lowercased().contains("morale")
        }
        #expect(moraleFinding != nil, "Morale at 30% should be flagged")
    }

    @Test func cabinetNotesMissingObjectives() {
        var campaign = sampleCampaign()
        campaign.objectives = []
        let briefing = Cabinet.convene(on: campaign)
        #expect(briefing.findings.contains { $0.title.contains("No campaign objective") })
    }

    @Test func objectivesSilenceTheWarning() {
        var campaign = sampleCampaign()
        campaign.objectives = ["Hold the line"]
        let briefing = Cabinet.convene(on: campaign)
        #expect(!briefing.findings.contains { $0.title.contains("No campaign objective") })
    }

    @Test func cabinetReportsUnknownDiplomacy() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        #expect(briefing.findings.contains { $0.department == .diplomacy })
    }

    @Test func emptyCampaignStillBriefed() {
        let campaign = Campaign(name: "Empty")
        let briefing = Cabinet.convene(on: campaign)
        #expect(!briefing.findings.isEmpty, "Even an empty campaign should produce a briefing")
    }

    @Test func draftingRespectsEmergencyStop() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        var settings = AppSettings.default
        settings.emergencyStopEngaged = true

        let drafted = Cabinet.draftOrders(from: briefing, existing: [], settings: settings)
        #expect(drafted.isEmpty, "No orders may be drafted while the emergency stop is engaged")
    }

    @Test func draftingProducesOrdersWhenReleased() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        let drafted = Cabinet.draftOrders(from: briefing, existing: [], settings: .default)
        #expect(!drafted.isEmpty)
    }

    @Test func draftingDoesNotDuplicate() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        let first = Cabinet.draftOrders(from: briefing, existing: [], settings: .default)
        #expect(!first.isEmpty)

        // Meeting again with the same intelligence and the same orders on file.
        let second = Cabinet.draftOrders(from: briefing, existing: first, settings: .default)
        #expect(second.isEmpty, "Re-running the cabinet must not duplicate live orders")
    }

    @Test func rejectedOrderCanBeRaisedAgain() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        var first = Cabinet.draftOrders(from: briefing, existing: [], settings: .default)
        #expect(!first.isEmpty)
        first[0].status = .rejected

        let second = Cabinet.draftOrders(from: briefing, existing: first, settings: .default)
        #expect(second.contains { $0.dedupeKey == first[0].dedupeKey },
                "A rejected order's action may be proposed again")
    }

    @Test func draftedOrdersCarryEverythingNeeded() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        let drafted = Cabinet.draftOrders(from: briefing, existing: [], settings: .default)
        for order in drafted {
            #expect(!order.objective.isEmpty, "\(order.title) has no objective")
            #expect(!order.reasoning.isEmpty, "\(order.title) has no reasoning")
            #expect(!order.risk.isEmpty, "\(order.title) does not state its risk")
            #expect(order.confidence >= 0 && order.confidence <= 1)
            #expect(!order.guidedSteps.isEmpty, "\(order.title) has no guided steps")
            #expect(order.expiresAt != nil, "\(order.title) has no expiry")
            #expect(order.status == .pending)
        }
    }

    @Test func draftedOrdersAreStampedWithTheCampaign() {
        let campaign = sampleCampaign()
        let briefing = Cabinet.convene(on: campaign)
        let drafted = Cabinet.draftOrders(from: briefing, existing: [], settings: .default)
        for order in drafted {
            #expect(order.campaignID == campaign.id)
        }
    }

    @Test func evidenceQualityIsCounted() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        #expect(briefing.evidenceQuality.observed > 0)
    }

    @Test func nationalStatusReflectsWorstFinding() {
        let briefing = Cabinet.convene(on: sampleCampaign())
        // The 30% morale province should make this at least caution.
        #expect(briefing.nationalStatus == .critical || briefing.nationalStatus == .caution)
    }

    @Test func briefingIsDeterministic() {
        let campaign = sampleCampaign()
        let first = Cabinet.convene(on: campaign)
        let second = Cabinet.convene(on: campaign)
        #expect(first.findings.count == second.findings.count)
        #expect(first.nationalStatus == second.nationalStatus)
    }

    @Test func conflictsOnlyReportedWhenBothSidesPropose() {
        // An empty campaign proposes almost nothing, so it should not manufacture
        // a conflict.
        let briefing = Cabinet.convene(on: Campaign(name: "Empty"))
        for conflict in briefing.conflicts {
            #expect(conflict.departments.count >= 2, "A conflict needs at least two departments")
            #expect(!conflict.resolution.isEmpty, "A conflict must come with a resolution")
        }
    }
}

// MARK: - Strategy rules

struct StrategyRulesTests {

    @Test func worstStatusWins() {
        #expect(StrategyRules.worst([.sound, .caution]) == .caution)
        #expect(StrategyRules.worst([.caution, .critical]) == .critical)
        #expect(StrategyRules.worst([.sound, .unknown]) == .sound)
        #expect(StrategyRules.worst([]) == .unknown)
    }

    @Test func freshnessThreshold() {
        #expect(StrategyRules.isFresh(Date()))
        #expect(!StrategyRules.isFresh(Date().addingTimeInterval(-60 * 60 * 24)))
    }

    @Test func hoursRemainingArithmetic() {
        #expect(StrategyRules.hoursRemaining(stock: 1200, income: 100) == 12)
        #expect(StrategyRules.hoursRemaining(stock: 1200, income: 0) == nil)
        #expect(StrategyRules.hoursRemaining(stock: nil, income: 100) == nil)
    }

    @Test func terrainLabel() {
        #expect(StrategyRules.terrainLabel(0.5) == "+50%")
        #expect(StrategyRules.terrainLabel(-0.5) == "-50%")
        #expect(StrategyRules.terrainLabel(nil) == "no bonus")
    }
}

// MARK: - Persistence and interchange

struct PersistenceTests {

    @Test func campaignRoundTripsThroughJSON() throws {
        var campaign = Campaign(name: "Round Trip")
        campaign.nation.dayOfGame = 7
        campaign.objectives = ["Hold the line", "Take the port"]
        campaign.provinces = [
            ProvinceRecord(
                name: "Normandy", isCapital: false, isUrban: true, morale: 75,
                produces: .food, terrain: .plains, buildings: [
                    BuildingRecord(name: "Industry", level: 2, maxLevel: 5)
                ], isOwned: true, provenance: .observed, observedAt: Date()
            )
        ]

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(campaign)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Campaign.self, from: data)

        #expect(decoded.name == campaign.name)
        #expect(decoded.nation.dayOfGame == 7)
        #expect(decoded.objectives.count == 2)
        #expect(decoded.provinces.count == 1)
        #expect(decoded.provinces.first?.buildings.first?.level == 2)
    }

    @Test func orderRoundTripsWithGuidedSteps() throws {
        var order = Order(
            title: "Garrison Bavaria", department: .army, objective: "Move a garrison",
            dedupeKey: "army.garrison.bavaria",
            guidedSteps: [GuidedStep(instruction: "Select the army", location: "Map", expectedResult: "Army opens")]
        )
        order.status = .approved
        order.commanderNote = "Do it tonight"

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(order)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Order.self, from: data)

        #expect(decoded.status == .approved)
        #expect(decoded.commanderNote == "Do it tonight")
        #expect(decoded.guidedSteps.count == 1)
        #expect(decoded.dedupeKey == "army.garrison.bavaria")
    }

    @Test func orderOutcomeSurvivesJSON() throws {
        var order = Order(
            title: "Garrison Bavaria", department: .army, objective: "Move a garrison",
            dedupeKey: "army.garrison.bavaria"
        )
        order.status = .completed
        order.outcome = .achieved

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(order)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Order.self, from: data)

        #expect(decoded.status == .completed)
        #expect(decoded.outcome == .achieved)
    }

    @Test func orderWithoutAnOutcomeWritesNoneAndStillDecodes() throws {
        let order = Order(title: "T", department: .army, objective: "O", dedupeKey: "k")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(order)
        #expect(!String(decoding: data, as: UTF8.self).contains("outcome"),
                "An order with no recorded outcome writes no outcome key")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Order.self, from: data)
        #expect(decoded.outcome == nil)
    }

    @Test func settingsRoundTrip() throws {
        var settings = AppSettings.default
        settings.emergencyStopEngaged = true
        settings.simulationIterations = 500

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        #expect(decoded.emergencyStopEngaged)
        #expect(decoded.simulationIterations == 500)
    }

    @Test func interchangeSchemaVersionIsStable() {
        #expect(InterchangeDocument.currentSchemaVersion >= 1)
    }

    @Test func provinceHelpersBehave() {
        var province = ProvinceRecord(
            name: "Test", isCapital: false, isUrban: true, morale: 80,
            produces: nil, terrain: .plains, buildings: [], isOwned: true,
            provenance: .observed, observedAt: Date()
        )
        #expect(province.fortificationLevel == 0)
        #expect(province.fortificationReduction == 0)

        province.buildings = [BuildingRecord(name: "Fortification", level: 3, maxLevel: 5)]
        #expect(province.fortificationLevel == 3)
        #expect(abs(province.fortificationReduction - 0.3) < 0.001)
    }

    @Test func fortificationReductionIsCapped() {
        var province = ProvinceRecord(
            name: "Test", isCapital: false, isUrban: false, morale: 80,
            produces: nil, terrain: .plains, buildings: [], isOwned: true,
            provenance: .observed, observedAt: Date()
        )
        province.buildings = [BuildingRecord(name: "Bunker", level: 20, maxLevel: 20)]
        #expect(province.fortificationReduction <= 0.5)
    }

    @Test func moraleCriticalityThreshold() {
        var province = ProvinceRecord(
            name: "Test", isCapital: false, isUrban: false, morale: 50,
            produces: nil, terrain: .plains, buildings: [], isOwned: true,
            provenance: .observed, observedAt: Date()
        )
        #expect(!province.isMoraleCritical)
        province.morale = 30
        #expect(province.isMoraleCritical)
    }

    @Test func campaignDerivedFigures() {
        var campaign = Campaign(name: "Derived")
        campaign.provinces = [
            ProvinceRecord(name: "A", isCapital: false, isUrban: false, morale: 80,
                           produces: nil, terrain: .plains, buildings: [], isOwned: true,
                           provenance: .observed, observedAt: Date()),
            ProvinceRecord(name: "B", isCapital: false, isUrban: false, morale: 40,
                           produces: nil, terrain: .plains, buildings: [], isOwned: true,
                           provenance: .observed, observedAt: Date()),
        ]
        #expect(campaign.averageMorale == 60)
        #expect(campaign.criticalProvinces.isEmpty, "40% is not below the critical threshold")
    }

    @Test func emptyCampaignHasNoDerivedFigures() {
        let campaign = Campaign(name: "Empty")
        #expect(campaign.averageMorale == nil)
        #expect(campaign.friendlyUnitCount == 0)
        #expect(campaign.enemyArmies.isEmpty)
        #expect(campaign.friendlyComposition.isEmpty)
    }

    @Test func exchangeDocumentLayoutIsVersioned() {
        let document = InterchangeDocument(
            schemaVersion: InterchangeDocument.currentSchemaVersion,
            exportedAt: Date(),
            campaign: Campaign(name: "Doc"),
            orders: []
        )
        #expect(document.schemaVersion == InterchangeDocument.currentSchemaVersion)
    }

    @Test func unsupportedSchemaIsRefused() {
        let error = StoreError.unsupportedSchema(99)
        #expect(error.errorDescription?.contains("newer version") == true)
    }
}

// MARK: - Collection session

struct CollectionSessionTests {

    @Test func sessionStartsIdle() {
        let session = CollectionSession(timeout: 60)
        #expect(session.state == .idle)
    }

    @Test func sessionRunsAndStops() {
        let session = CollectionSession(timeout: 60)
        session.start()
        #expect(session.state == .running)
        session.stop()
        #expect(session.state == .stopped)
    }

    @Test func processingRejectedWhenNotRunning() async {
        let session = CollectionSession(timeout: 60)
        let result = await session.process(imageData: Data(), doctrine: .allies)
        #expect(result == nil)
    }

    @Test func summaryOnlyAfterStart() {
        let session = CollectionSession(timeout: 60)
        #expect(session.summary == nil)
        session.start()
        #expect(session.summary != nil)
        session.stop()
    }

    @Test func invalidImageIsCountedUnreadable() async {
        let session = CollectionSession(timeout: 60)
        session.start()
        let result = await session.process(imageData: Data([0x00, 0x01, 0x02]), doctrine: .allies)
        #expect(result == nil)
        #expect(session.framesUnreadable == 1)
        session.stop()
    }

    @Test func sessionCanBeFailed() {
        let session = CollectionSession(timeout: 60)
        session.start()
        session.fail("Camera unavailable")
        if case .failed(let message) = session.state {
            #expect(message == "Camera unavailable")
        } else {
            Issue.record("Expected a failed state")
        }
    }

    @Test func logRecordsEntries() {
        let session = CollectionSession(timeout: 60)
        session.start()
        #expect(!session.log.isEmpty, "Starting a session should be logged")
        session.stop()
    }

    @Test func sessionCountersStartAtZero() {
        let session = CollectionSession(timeout: 60)
        session.start()
        #expect(session.framesRead == 0)
        #expect(session.framesSkipped == 0)
        #expect(session.recordsCreated == 0)
        session.stop()
    }
}

// MARK: - Research and diplomacy observations

struct ObservationAdviceTests {

    private func campaign(research: [ResearchEntry] = [], diplomacy: [DiplomacyEntry] = []) -> Campaign {
        var campaign = Campaign(name: "Observed Round")
        campaign.nation.dayOfGame = 10
        campaign.research = research
        campaign.diplomacy = diplomacy
        return campaign
    }

    private func researchEntry(_ unit: String, _ level: Int, day: Int) -> ResearchEntry {
        ResearchEntry(
            unit: unit, level: level, dayOfAvailability: day,
            cost: [.food: 1200], provenance: .observed, observedAt: Date()
        )
    }

    private func diplomacyEntry(_ nation: String, _ relation: DiplomaticRelation) -> DiplomacyEntry {
        DiplomacyEntry(nation: nation, relation: relation, provenance: .observed, observedAt: Date())
    }

    @Test func researchAdvisorUsesAnAvailableObservation() {
        let result = ResearchAdvisor.findings(for: campaign(research: [researchEntry("Infantry", 3, day: 8)]))
        let finding = result.first { $0.department == .research && $0.title.contains("available to research") }
        #expect(finding != nil, "An available research entry should be advised")
        #expect(finding?.severity == .caution)
        #expect(finding?.evidence.count == 1)
        #expect(finding?.proposal != nil)
    }

    @Test func researchAdvisorReportsAnUpcomingObservation() {
        let result = ResearchAdvisor.findings(for: campaign(research: [researchEntry("Infantry", 3, day: 20)]))
        let finding = result.first { $0.title.contains("not yet available") }
        #expect(finding != nil, "A future entry should be reported as upcoming")
        #expect(finding?.severity == .sound)
        #expect(finding?.proposal == nil, "Nothing can be started yet")
    }

    @Test func researchAdvisorFallsBackWithoutObservations() {
        var campaign = Campaign(name: "No Observations")
        campaign.nation.dayOfGame = 10
        #expect(ResearchAdvisor.findings(for: campaign).isEmpty)
    }

    @Test func diplomacyAdvisorReportsWarAsCritical() {
        let result = DiplomacyAdvisor.findings(for: campaign(diplomacy: [diplomacyEntry("Germany", .war)]))
        let finding = result.first { $0.title.contains("At war with Germany") }
        #expect(finding != nil, "A war on the diplomacy list should be advised")
        #expect(finding?.severity == .critical)
        #expect(finding?.evidence.count == 1)
    }

    @Test func diplomacyAdvisorReportsAlliesAsSound() {
        let result = DiplomacyAdvisor.findings(for: campaign(diplomacy: [
            diplomacyEntry("France", .coalition), diplomacyEntry("Italy", .sharedIntelligence),
        ]))
        #expect(result.contains { $0.title.contains("Aligned with France") && $0.severity == .sound })
        #expect(result.contains { $0.title.contains("further relation") && $0.severity == .sound })
    }

    @Test func diplomacyAdvisorKeepsTheOldFindingWithoutObservations() {
        let result = DiplomacyAdvisor.findings(for: campaign())
        #expect(result.count == 1)
        #expect(result.first?.title == "No diplomatic picture on file")
        #expect(result.first?.severity == .unknown)
    }

    @Test func cabinetCountsObservationProvenance() {
        let briefing = Cabinet.convene(on: campaign(research: [researchEntry("Infantry", 3, day: 8)]))
        #expect(briefing.evidenceQuality.observed > 0)
    }

    @Test func researchObservationSurvivesJSON() throws {
        var campaign = Campaign(name: "Persist")
        campaign.research = [researchEntry("Infantry", 3, day: 8)]
        campaign.diplomacy = [diplomacyEntry("Germany", .war)]

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(campaign)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Campaign.self, from: data)

        #expect(decoded.research.count == 1)
        #expect(decoded.research.first?.dayOfAvailability == 8)
        #expect(decoded.diplomacy.count == 1)
        #expect(decoded.diplomacy.first?.relation == .war)
    }

    @Test func olderCampaignWithoutObservationsStillDecodes() throws {
        // A campaign file written before the research tree and diplomacy list
        // were extracted has neither key; it must still open, with both empty.
        let legacy = """
        {"id":"11111111-1111-1111-1111-111111111111","name":"Legacy",
         "nation":{"name":"X","doctrine":"Allies","dayOfGame":3,"victoryPoints":0,"provinceCount":0,"isPremium":false},
         "createdAt":"2026-01-01T10:00:00Z","updatedAt":"2026-01-01T10:00:00Z",
         "provinces":[],"armies":[],"intel":[],
         "economy":{"stock":{},"hourlyIncome":{},"provenance":"unreadable","observedAt":"2026-01-01T10:00:00Z"},
         "production":[],"objectives":[]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let campaign = try decoder.decode(Campaign.self, from: Data(legacy.utf8))
        #expect(campaign.name == "Legacy")
        #expect(campaign.research.isEmpty)
        #expect(campaign.diplomacy.isEmpty)
        #expect(campaign.market.isEmpty)
    }
}

// MARK: - Market offers

struct MarketAdviceTests {

    private func campaign(stock: [ResourceType: Double],
                          income: [ResourceType: Double],
                          market: [MarketOffer]) -> Campaign {
        var campaign = Campaign(name: "Market Round")
        campaign.nation.dayOfGame = 10
        campaign.economy = EconomySnapshot(
            stock: stock, hourlyIncome: income, provenance: .observed, observedAt: Date()
        )
        campaign.market = market
        return campaign
    }

    private func offer(_ resource: ResourceType, quantity: Double, price: Double,
                       _ direction: MarketDirection) -> MarketOffer {
        MarketOffer(
            resource: resource, quantity: quantity, price: price,
            direction: direction, provenance: .observed, observedAt: Date()
        )
    }

    @Test func productionAdvisorAdvisesBuyingFromARealOffer() {
        let campaign = campaign(
            stock: [.food: 400, .metal: 9_000],
            income: [.food: 100, .metal: 100],
            market: [offer(.food, quantity: 10_000, price: 1_200, .buy)]
        )
        let findings = ProductionAdvisor.findings(for: campaign)
        let finding = findings.first { $0.title.contains("Buy Food on the market") }
        #expect(finding != nil, "A short resource on offer should be advised for purchase")
        #expect(finding?.department == .production)
        #expect(finding?.severity == .caution)
        #expect(finding?.evidence.count == 1)
        #expect(finding?.proposal?.dedupeKey == "market.buy.food")
        #expect(finding?.detail.contains("10.0k") == true)
        #expect(finding?.detail.contains("1.2k") == true)
    }

    @Test func productionAdvisorPicksTheCheapestBuyOfferPerUnit() {
        let campaign = campaign(
            stock: [.food: 400],
            income: [.food: 100],
            market: [
                offer(.food, quantity: 10_000, price: 2_000, .buy),
                offer(.food, quantity: 5_000, price: 500, .buy),
            ]
        )
        let finding = ProductionAdvisor.findings(for: campaign)
            .first { $0.title.contains("Buy Food on the market") }
        #expect(finding?.detail.contains("5.0k") == true, "The cheapest per-unit offer should be named")
        #expect(finding?.detail.contains("500") == true)
    }

    @Test func productionAdvisorKeepsItsFindingsWithoutMarketOffers() {
        let withMarket = campaign(
            stock: [.food: 400], income: [.food: 100],
            market: [offer(.food, quantity: 10_000, price: 1_200, .buy)]
        )
        var withoutMarket = withMarket
        withoutMarket.market = []
        let before = ProductionAdvisor.findings(for: withoutMarket)
        #expect(!before.contains { $0.title.contains("market") }, "No market offers means no buying advice")
        #expect(ProductionAdvisor.findings(for: withMarket).count == before.count + 1)
    }

    @Test func productionAdvisorDoesNotBuyFromASellOffer() {
        let campaign = campaign(
            stock: [.food: 400], income: [.food: 100],
            market: [offer(.food, quantity: 10_000, price: 1_200, .sell)]
        )
        #expect(!ProductionAdvisor.findings(for: campaign).contains { $0.title.contains("Buy Food on the market") })
    }

    @Test func logisticsAdvisorAdvisesSellingSurplusFromARealOffer() {
        let campaign = campaign(
            stock: [.food: 9_000, .metal: 400],
            income: [.food: 100, .metal: 100],
            market: [offer(.food, quantity: 10_000, price: 1_200, .sell)]
        )
        let findings = LogisticsAdvisor.findings(for: campaign)
        let finding = findings.first { $0.title.contains("Sell surplus Food on the market") }
        #expect(finding != nil, "A surplus resource on offer should be advised for sale")
        #expect(finding?.department == .logistics)
        #expect(finding?.severity == .sound)
        #expect(finding?.evidence.count == 1)
        #expect(finding?.proposal?.dedupeKey == "market.sell.food")
        #expect(finding?.detail.contains("90 hours") == true)
    }

    @Test func logisticsAdvisorKeepsItsFindingsWithoutMarketOffers() {
        let withMarket = campaign(
            stock: [.food: 9_000], income: [.food: 100],
            market: [offer(.food, quantity: 10_000, price: 1_200, .sell)]
        )
        var withoutMarket = withMarket
        withoutMarket.market = []
        let before = LogisticsAdvisor.findings(for: withoutMarket)
        #expect(!before.contains { $0.title.contains("market") }, "No market offers means no selling advice")
        #expect(LogisticsAdvisor.findings(for: withMarket).count == before.count + 1)
    }

    @Test func logisticsAdvisorDoesNotSellFromABuyOffer() {
        let campaign = campaign(
            stock: [.food: 9_000], income: [.food: 100],
            market: [offer(.food, quantity: 10_000, price: 1_200, .buy)]
        )
        #expect(!LogisticsAdvisor.findings(for: campaign).contains { $0.title.contains("Sell surplus Food on the market") })
    }

    @Test func cabinetCountsMarketProvenance() {
        var campaign = Campaign(name: "Market Round")
        campaign.market = [offer(.food, quantity: 10_000, price: 1_200, .buy)]
        let briefing = Cabinet.convene(on: campaign)
        #expect(briefing.evidenceQuality.observed > 0)
    }

    @Test func marketOffersSurviveJSON() throws {
        var campaign = Campaign(name: "Persist")
        campaign.market = [offer(.oil, quantity: 2_500, price: 300, .sell)]

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(campaign)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Campaign.self, from: data)

        #expect(decoded.market.count == 1)
        #expect(decoded.market.first?.resource == .oil)
        #expect(decoded.market.first?.quantity == 2_500)
        #expect(decoded.market.first?.price == 300)
        #expect(decoded.market.first?.direction == .sell)
    }
}

// MARK: - Live screen capture

struct LiveCaptureTests {

    private func record(_ record: LiveCaptureRecord) -> Data {
        guard let data = LiveCaptureCoding.line(record) else {
            Issue.record("A record should encode")
            return Data()
        }
        return data
    }

    @Test func recordsRoundTripThroughTheContainerFormat() {
        let line = LiveCaptureLine(t: "Food", x: 0.1, y: 0.8, w: 0.2, h: 0.05, c: 0.9)
        let original = LiveCaptureRecord(kind: .frame, at: 1_700_000_000, lines: [line])

        let decoded = LiveCaptureCoding.record(record(original))
        #expect(decoded?.kind == .frame)
        #expect(decoded?.lines?.count == 1)
        #expect(decoded?.lines?.first?.t == "Food")
        #expect(decoded?.lines?.first?.c == 0.9)
        #expect(decoded?.lines?.first?.w == 0.2)
    }

    @Test func endedRecordCarriesItsReason() {
        let original = LiveCaptureRecord(kind: .ended, at: 1_700_000_000, reason: "Stopped from Control Centre.")
        let decoded = LiveCaptureCoding.record(record(original))
        #expect(decoded?.kind == .ended)
        #expect(decoded?.reason == "Stopped from Control Centre.")
        #expect(decoded?.lines == nil)
    }

    @Test func recognisedTextKeepsTheReadBoundingBox() {
        let line = LiveCaptureLine(t: "Food", x: 0.1, y: 0.8, w: 0.2, h: 0.05, c: 0.9)
        let record = LiveCaptureRecord(kind: .frame, at: 0, lines: [line])
        let text = record.recognisedText
        #expect(text.count == 1)
        #expect(text.first?.text == "Food")
        #expect(text.first?.boundingBox.origin.x == 0.1)
        #expect(text.first?.boundingBox.origin.y == 0.8)
        #expect(text.first?.boundingBox.width == 0.2)
        #expect(text.first?.confidence == 0.9)
    }

    @Test func hostReadsOnlyWhatWasAppendedAfterArming() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("warcabinet-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let capture = ReplayKitCapture(container: container)
        capture.arm(timeout: 60)

        // The extension owns the records file: a broadcast clears it and
        // appends from the top.
        let url = try #require(LiveCaptureWire.recordsURL(in: container))
        FileManager.default.createFile(atPath: url.path, contents: nil)

        var received: [[RecognisedText]] = []
        capture.onFrame = { received.append($0.text) }

        var data = record(LiveCaptureRecord(kind: .started, at: Date().timeIntervalSince1970, timeout: 60))
        data.append(record(LiveCaptureRecord(
            kind: .frame, at: Date().timeIntervalSince1970,
            lines: [LiveCaptureLine(t: "Food", x: 0, y: 0.9, w: 0.1, h: 0.05, c: 0.9)]
        )))
        try data.write(to: url)

        let records = capture.readNewRecords()
        #expect(records.count == 2)
        #expect(capture.isCapturing)
        #expect(received.count == 1)
        #expect(received.first?.first?.text == "Food")

        // The same records are not read twice.
        #expect(capture.readNewRecords().isEmpty)
        #expect(received.count == 1)
    }

    @Test func stopRequestIsWrittenForTheExtension() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("warcabinet-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let capture = ReplayKitCapture(container: container)
        capture.arm(timeout: 60)

        let url = try #require(LiveCaptureWire.recordsURL(in: container))
        FileManager.default.createFile(atPath: url.path, contents: nil)
        try record(LiveCaptureRecord(kind: .started, at: Date().timeIntervalSince1970, timeout: 60))
            .write(to: url)
        _ = capture.readNewRecords()
        #expect(capture.isCapturing)

        capture.stop()
        let stopURL = try #require(LiveCaptureWire.stopRequestURL(in: container))
        #expect(FileManager.default.fileExists(atPath: stopURL.path))
    }

    @Test func endedRecordEndsTheCapture() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("warcabinet-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let capture = ReplayKitCapture(container: container)
        capture.arm(timeout: 60)
        let url = try #require(LiveCaptureWire.recordsURL(in: container))
        FileManager.default.createFile(atPath: url.path, contents: nil)

        var endedReason: String?
        capture.onEnded = { endedReason = $0 }

        var data = record(LiveCaptureRecord(kind: .started, at: Date().timeIntervalSince1970, timeout: 60))
        data.append(record(LiveCaptureRecord(kind: .ended, at: Date().timeIntervalSince1970, reason: "Live capture timed out after 60 seconds.")))
        try data.write(to: url)

        _ = capture.readNewRecords()
        #expect(!capture.isCapturing)
        #expect(endedReason == "Live capture timed out after 60 seconds.")
    }

    @Test func armTellsTheExtensionTheTimeout() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("warcabinet-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let capture = ReplayKitCapture(container: container)
        capture.arm(timeout: 300)

        let url = try #require(LiveCaptureWire.armURL(in: container))
        let arm = try JSONDecoder().decode(LiveCaptureArm.self, from: Data(contentsOf: url))
        #expect(arm.timeoutSeconds == 300)
    }
}

// MARK: - Ranking from decisions

struct DecisionRankingTests {

    private func decided(_ key: String,
                         _ department: Department,
                         _ status: OrderStatus,
                         evidence: [UUID] = []) -> Order {
        var order = Order(
            title: "T-\(key)", department: department, objective: "Objective \(key)",
            dedupeKey: key, evidence: evidence
        )
        order.status = status
        return order
    }

    private func completed(_ key: String,
                           _ department: Department,
                           _ outcome: OrderOutcome?) -> Order {
        var order = decided(key, department, .completed)
        order.outcome = outcome
        return order
    }

    private func briefing(_ proposals: [(key: String, department: Department, confidence: Double)]) -> Briefing {
        let findings = proposals.map { proposal in
            Finding(
                department: proposal.department,
                title: "T-\(proposal.key)",
                detail: "Reasoning",
                severity: .caution,
                confidence: proposal.confidence,
                evidence: [],
                proposal: Finding.OrderProposal(
                    objective: "Objective \(proposal.key)",
                    dedupeKey: proposal.key
                )
            )
        }
        return Briefing(
            campaignID: UUID(),
            generatedAt: Date(),
            findings: findings,
            conflicts: [],
            priorities: [],
            nationalStatus: .caution,
            evidenceQuality: Briefing.EvidenceQuality(observed: 0, estimated: 0, unreadable: 0)
        )
    }

    @Test func historyCountsOnlyTheDecidedOrders() {
        let history = DecisionHistory(orders: [
            decided("a", .army, .approved), decided("a", .army, .approved),
            decided("b", .army, .rejected), decided("c", .air, .failed),
            decided("d", .naval, .pending), decided("e", .naval, .completed),
            decided("f", .naval, .expired),
        ])
        #expect(history.tally(forAction: "a") == DecisionHistory.Tally(approved: 2))
        #expect(history.tally(forAction: "b") == DecisionHistory.Tally(rejected: 1))
        #expect(history.tally(forAction: "d") == DecisionHistory.Tally())
        #expect(history.tally(forAction: "e") == DecisionHistory.Tally(approved: 1))
        #expect(history.tally(for: .army) == DecisionHistory.Tally(approved: 2, rejected: 1))
        #expect(history.tally(for: .air) == DecisionHistory.Tally(rejected: 1))
        #expect(history.tally(for: .naval) == DecisionHistory.Tally(approved: 1))
    }

    @Test func historyCountsRecordedOutcomesOnCompletedOrdersOnly() {
        var approvedWithOutcome = decided("a", .army, .approved)
        approvedWithOutcome.outcome = .achieved
        let history = DecisionHistory(orders: [
            completed("c", .army, .achieved),
            completed("d", .army, .notAchieved),
            completed("e", .air, .unknown),
            completed("f", .air, nil),
            approvedWithOutcome,
        ])
        #expect(history.outcomeTally(for: .army) == DecisionHistory.OutcomeTally(achieved: 1, missed: 1))
        #expect(history.outcomeTally(for: .air) == DecisionHistory.OutcomeTally(),
                "Unknown and unrecorded outcomes count neither way")
        #expect(history.outcomeTally(for: .naval) == DecisionHistory.OutcomeTally())
    }

    @Test func achievedAdviceWeighsAboveMissedAdvice() {
        let drafted = Cabinet.draftOrders(
            from: briefing([("a", .army, 0.5), ("b", .air, 0.5), ("c", .naval, 0.5)]),
            existing: [
                completed("done", .army, .achieved),
                completed("missed", .air, .notAchieved),
                completed("plain", .naval, nil),
            ],
            settings: .default
        )
        let army = drafted.first { $0.department == .army }
        let air = drafted.first { $0.department == .air }
        let naval = drafted.first { $0.department == .naval }
        #expect((army?.confidence ?? 0) > (naval?.confidence ?? 1), "Achieved advice outweighs unjudged advice")
        #expect((naval?.confidence ?? 0) > (air?.confidence ?? 1), "Missed advice weighs below unjudged advice")
    }

    @Test func unknownOutcomeCountsNeitherWay() {
        let withUnknown = Cabinet.draftOrders(
            from: briefing([("a", .army, 0.5)]),
            existing: [completed("x", .army, .unknown)],
            settings: .default
        )
        let withNone = Cabinet.draftOrders(
            from: briefing([("a", .army, 0.5)]),
            existing: [completed("x", .army, nil)],
            settings: .default
        )
        #expect(withUnknown.first?.confidence == withNone.first?.confidence)
        #expect(withUnknown.first?.confidence == 0.6) // 0.5 + the department's 0.10; no outcome weighs
    }

    @Test func outcomeWeighsTheDepartmentWithoutTouchingTheProposal() {
        let evidenceID = UUID()
        let finding = Finding(
            department: .army,
            title: "T-k",
            detail: "Reasoning",
            severity: .caution,
            confidence: 0.5,
            evidence: [evidenceID],
            proposal: Finding.OrderProposal(
                objective: "Objective k",
                dedupeKey: "k",
                affectedTargets: ["Bavaria"],
                estimatedMinutes: 30,
                expectedBenefit: "Benefit",
                risk: "Risk"
            )
        )
        let briefing = Briefing(
            campaignID: UUID(), generatedAt: Date(), findings: [finding],
            conflicts: [], priorities: [], nationalStatus: .caution,
            evidenceQuality: Briefing.EvidenceQuality(observed: 1, estimated: 0, unreadable: 0)
        )
        let drafted = Cabinet.draftOrders(
            from: briefing,
            existing: [completed("done", .army, .achieved)],
            settings: .default
        )
        let order = drafted.first
        #expect(order?.dedupeKey == "k")
        #expect(order?.objective == "Objective k")
        #expect(order?.title == "T-k")
        #expect(order?.reasoning == "Reasoning")
        #expect(order?.evidence == [evidenceID])
        #expect(order?.affectedTargets == ["Bavaria"])
        #expect(order?.estimatedMinutes == 30)
        #expect(order?.expectedBenefit == "Benefit")
        #expect(order?.risk == "Risk")
        #expect(order?.confidence == 0.7) // 0.5 + the department's 0.10 + its achieved outcome's 0.10
    }

    @Test func repeatedlyRejectedActionRanksBelowAnApprovedOne() {
        let drafted = Cabinet.draftOrders(
            from: briefing([("rejected", .army, 0.6), ("approved", .army, 0.6)]),
            existing: [
                decided("rejected", .army, .rejected), decided("rejected", .army, .rejected),
                decided("approved", .army, .completed), decided("approved", .army, .completed),
            ],
            settings: .default
        )
        #expect(drafted.count == 2)
        #expect(drafted.first?.dedupeKey == "approved")
        #expect((drafted.first?.confidence ?? 0) > 0.6)
        #expect((drafted.last?.confidence ?? 1) < 0.6)
    }

    @Test func failedOrdersCountAgainstTheirAdvice() {
        let drafted = Cabinet.draftOrders(
            from: briefing([("tripped", .army, 0.5), ("fresh", .army, 0.5)]),
            existing: [decided("tripped", .army, .failed)],
            settings: .default
        )
        #expect(drafted.first?.dedupeKey == "fresh")
        #expect((drafted.last?.confidence ?? 1) < 0.5)
    }

    @Test func departmentWithAccurateAdviceOutweighsOneThatWasWrong() {
        let drafted = Cabinet.draftOrders(
            from: briefing([("a", .army, 0.5), ("b", .air, 0.5)]),
            existing: [decided("x", .army, .approved), decided("y", .air, .failed)],
            settings: .default
        )
        let army = drafted.first { $0.department == .army }
        let air = drafted.first { $0.department == .air }
        #expect((army?.confidence ?? 0) > 0.5)
        #expect((air?.confidence ?? 0) < 0.5)
        #expect((army?.confidence ?? 0) > (air?.confidence ?? 1))
    }

    @Test func rankingChangesNothingButConfidence() {
        let evidenceID = UUID()
        var finding = Finding(
            department: .army,
            title: "T-k",
            detail: "Reasoning",
            severity: .caution,
            confidence: 0.5,
            evidence: [evidenceID],
            proposal: Finding.OrderProposal(
                objective: "Objective k",
                dedupeKey: "k",
                affectedTargets: ["Bavaria"],
                estimatedMinutes: 30,
                expectedBenefit: "Benefit",
                risk: "Risk"
            )
        )
        finding.detail = "Reasoning"
        let briefing = Briefing(
            campaignID: UUID(), generatedAt: Date(), findings: [finding],
            conflicts: [], priorities: [], nationalStatus: .caution,
            evidenceQuality: Briefing.EvidenceQuality(observed: 1, estimated: 0, unreadable: 0)
        )
        let drafted = Cabinet.draftOrders(
            from: briefing,
            existing: [decided("x", .army, .approved)],
            settings: .default
        )
        let order = drafted.first
        #expect(order?.dedupeKey == "k")
        #expect(order?.objective == "Objective k")
        #expect(order?.title == "T-k")
        #expect(order?.reasoning == "Reasoning")
        #expect(order?.evidence == [evidenceID])
        #expect(order?.affectedTargets == ["Bavaria"])
        #expect(order?.estimatedMinutes == 30)
        #expect(order?.expectedBenefit == "Benefit")
        #expect(order?.risk == "Risk")
        #expect(order?.status == .pending)
        #expect(order?.confidence == 0.6) // 0.5 + the department's 0.10; no record for this action
    }

    @Test func confidenceStaysWithinZeroAndOne() {
        let history = DecisionHistory(orders: [
            decided("a", .army, .approved), decided("a", .army, .approved),
            decided("a", .army, .approved), decided("a", .army, .approved),
        ])
        #expect(DecisionRanking.confidence(1.0, forAction: "a", department: .army, history: history) == 1.0)
        #expect(DecisionRanking.confidence(0.0, forAction: "z", department: .naval, history: history) == 0.0)
    }

    @Test func equalConfidenceKeepsTheCabinetsOwnOrder() {
        let drafted = Cabinet.draftOrders(
            from: briefing([("b", .army, 0.5), ("a", .army, 0.5)]),
            existing: [],
            settings: .default
        )
        #expect(drafted.map(\.dedupeKey) == ["b", "a"])
    }

    @Test func noDecisionsLeaveProposalsAsTheCabinetMadeThem() {
        let drafting = Cabinet.draftOrders(
            from: briefing([("a", .army, 0.4), ("b", .naval, 0.7)]),
            existing: [],
            settings: .default
        )
        #expect(drafting.map(\.dedupeKey) == ["b", "a"])
        #expect(drafting.map(\.confidence) == [0.7, 0.4])
    }
}

// MARK: - Share extension hand-in

struct ShareInboxTests {

    private func temporaryContainer() throws -> URL {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("warcabinet-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        return container
    }

    @Test func roundIsPublishedForTheExtension() throws {
        let container = try temporaryContainer()
        defer { try? FileManager.default.removeItem(at: container) }

        let inbox = ShareInbox(container: container)
        let id = UUID()
        inbox.publish(round: id, name: "Europe 22", doctrine: .axis)

        let url = try #require(ShareWire.activeURL(in: container))
        let round = try JSONDecoder().decode(SharedRound.self, from: Data(contentsOf: url))
        #expect(round.id == id)
        #expect(round.name == "Europe 22")
        #expect(round.doctrine == Doctrine.axis.rawValue)
        #expect(round.asDoctrine == .axis)
    }

    @Test func clearingTheRoundRemovesTheHint() throws {
        let container = try temporaryContainer()
        defer { try? FileManager.default.removeItem(at: container) }

        let inbox = ShareInbox(container: container)
        inbox.publish(round: UUID(), name: "Europe 22", doctrine: .allies)
        inbox.clearActive()

        let url = try #require(ShareWire.activeURL(in: container))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func pendingReadsWhatTheExtensionWrote() throws {
        let container = try temporaryContainer()
        defer { try? FileManager.default.removeItem(at: container) }

        // What the extension writes: a folder per share, holding the images
        // and the share's record.
        let id = UUID()
        let campaignID = UUID()
        let folder = try #require(ShareWire.pendingURL(in: container))
            .appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("first".utf8).write(to: folder.appendingPathComponent("image-1"))
        try Data("second".utf8).write(to: folder.appendingPathComponent("image-2"))
        let capture = SharedCapture(
            id: id, campaignID: campaignID, campaignName: "Europe 22",
            doctrine: Doctrine.allies.rawValue, addedAt: 1_700_000_000,
            images: ["image-1", "image-2"]
        )
        try JSONEncoder().encode(capture).write(to: folder.appendingPathComponent("share.json"))

        let inbox = ShareInbox(container: container)
        let pending = inbox.pending()
        #expect(pending.count == 1)
        #expect(pending.first?.id == id)
        #expect(pending.first?.campaignID == campaignID)
        #expect(pending.first?.campaignName == "Europe 22")
        #expect(pending.first?.images == ["image-1", "image-2"])
        #expect(inbox.imageData(named: "image-1", in: capture) == Data("first".utf8))
        #expect(inbox.imageData(named: "missing", in: capture) == nil)
    }

    @Test func removingACaptureClearsItFromTheInbox() throws {
        let container = try temporaryContainer()
        defer { try? FileManager.default.removeItem(at: container) }

        let id = UUID()
        let folder = try #require(ShareWire.pendingURL(in: container))
            .appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let capture = SharedCapture(
            id: id, campaignID: UUID(), campaignName: "Europe 22",
            doctrine: Doctrine.allies.rawValue, addedAt: 1_700_000_000,
            images: ["image-1"]
        )
        try JSONEncoder().encode(capture).write(to: folder.appendingPathComponent("share.json"))

        let inbox = ShareInbox(container: container)
        #expect(inbox.pending().count == 1)
        inbox.remove(id)
        #expect(inbox.pending().isEmpty)
        #expect(inbox.imageData(named: "image-1", in: capture) == nil)
    }

    @Test func pendingIsEmptyWithoutAnInbox() {
        let inbox = ShareInbox(container: FileManager.default.temporaryDirectory
            .appendingPathComponent("warcabinet-absent-\(UUID().uuidString)", isDirectory: true))
        #expect(inbox.pending().isEmpty)
        inbox.remove(UUID())
        inbox.clearActive()
    }
}

// MARK: - Campaign digest

struct CampaignDigestTests {

    private func order(_ key: String, _ department: Department, _ status: OrderStatus) -> Order {
        var order = Order(
            title: "T-\(key)", department: department, objective: "Objective \(key)", dedupeKey: key
        )
        order.status = status
        return order
    }

    private func province(_ name: String, morale: Double, owned: Bool = true) -> ProvinceRecord {
        ProvinceRecord(
            name: name, isCapital: false, isUrban: false, morale: morale,
            produces: nil, terrain: .plains, buildings: [], isOwned: owned,
            provenance: .observed, observedAt: Date()
        )
    }

    @Test func digestCountsDecisionsTaken() {
        let digest = CampaignDigest.build(
            campaign: Campaign(name: "Round"),
            orders: [
                order("a", .army, .approved), order("b", .army, .inProgress),
                order("c", .air, .completed), order("d", .naval, .rejected),
                order("e", .industry, .failed), order("f", .production, .pending),
                order("g", .research, .expired), order("h", .logistics, .awaitingInformation),
            ],
            briefing: nil
        )
        #expect(digest.approved == 3)
        #expect(digest.rejected == 1)
        #expect(digest.failed == 1)
    }

    @Test func digestRanksDepartmentAccuracy() {
        let digest = CampaignDigest.build(
            campaign: Campaign(name: "Round"),
            orders: [
                order("a1", .army, .approved), order("a2", .army, .approved),
                order("a3", .army, .rejected), order("b1", .air, .approved),
                order("b2", .air, .rejected), order("c1", .naval, .failed),
            ],
            briefing: nil
        )
        #expect(digest.departments.map(\.department) == [.army, .air, .naval])
        #expect(digest.departments.first?.approved == 2)
        #expect(digest.departments.first?.total == 3)
        #expect(abs((digest.departments.first?.accuracy ?? 0) - 2.0 / 3.0) < 1e-9)
        #expect(digest.departments.first?.status == .caution)
        #expect(digest.departments.last?.accuracy == 0)
        #expect(digest.departments.last?.status == .critical)
    }

    @Test func digestListsOpenOrdersOnly() {
        let digest = CampaignDigest.build(
            campaign: Campaign(name: "Round"),
            orders: [
                order("p", .army, .pending), order("i", .army, .inProgress),
                order("a", .air, .approved), order("w", .air, .awaitingInformation),
                order("c", .naval, .completed), order("r", .naval, .rejected),
                order("f", .industry, .failed), order("e", .industry, .expired),
            ],
            briefing: nil
        )
        #expect(digest.openOrders.map(\.dedupeKey) == ["p", "i", "a", "w"])
    }

    @Test func digestNamesProvincesNeedingAttention() {
        var campaign = Campaign(name: "Round")
        campaign.provinces = [
            province("Hold", morale: 85),
            province("Watch", morale: 55),
            province("Crisis", morale: 30),
            province("Enemy", morale: 10, owned: false),
        ]
        let digest = CampaignDigest.build(campaign: campaign, orders: [], briefing: nil)
        #expect(digest.provincesNeedingAttention.map(\.name) == ["Crisis", "Watch"])
    }

    @Test func digestShowsTheLatestBriefingAndFreshness() {
        let generatedAt = Date().addingTimeInterval(-600)
        let collectionAt = Date().addingTimeInterval(-3600)
        var campaign = Campaign(name: "Round")
        campaign.lastCollection = CollectionRecord(
            startedAt: collectionAt.addingTimeInterval(-60), endedAt: collectionAt,
            framesRead: 3, framesUnreadable: 0, recordsCreated: 2, recordsUpdated: 0
        )
        let briefing = Briefing(
            campaignID: campaign.id, generatedAt: generatedAt,
            findings: [], conflicts: [], priorities: ["Army: Hold the line"],
            nationalStatus: .sound,
            evidenceQuality: Briefing.EvidenceQuality(observed: 2, estimated: 0, unreadable: 0)
        )
        let digest = CampaignDigest.build(campaign: campaign, orders: [], briefing: briefing)
        #expect(digest.briefing?.generatedAt == generatedAt)
        #expect(digest.lastBriefing == generatedAt)
        #expect(digest.lastCollection == collectionAt)
    }

    @Test func digestWithoutABriefingOrCollectionIsHonest() {
        let digest = CampaignDigest.build(campaign: Campaign(name: "Round"), orders: [], briefing: nil)
        #expect(digest.briefing == nil)
        #expect(digest.lastBriefing == nil)
        #expect(digest.lastCollection == nil)
        #expect(digest.departments.isEmpty)
        #expect(digest.provincesNeedingAttention.isEmpty)
        #expect(digest.openOrders.isEmpty)
    }
}

// MARK: - Province dossier

struct ProvinceDossierTests {

    private func province(name: String,
                          morale: Double = 80,
                          produces: ResourceType? = .food,
                          buildings: [BuildingRecord] = [],
                          observedAt: Date = Date()) -> ProvinceRecord {
        ProvinceRecord(
            name: name, isCapital: false, isUrban: true, morale: morale,
            produces: produces, terrain: .plains, buildings: buildings, isOwned: true,
            provenance: .observed, observedAt: observedAt
        )
    }

    private func order(_ title: String, _ targets: [String] = [], _ status: OrderStatus = .pending) -> Order {
        var order = Order(
            title: title, department: .army, objective: "Objective \(title)",
            dedupeKey: title, affectedTargets: targets
        )
        order.status = status
        return order
    }

    @Test func dossierCarriesTheObservedFactsAndBuildings() {
        let at = Date().addingTimeInterval(-120)
        let target = province(name: "Bavaria", morale: 62, produces: .metal, buildings: [
            BuildingRecord(name: "Industry", level: 2, maxLevel: 5),
            BuildingRecord(name: "Fortification", level: 3, maxLevel: 5),
        ], observedAt: at)
        let dossier = ProvinceDossier.build(province: target, orders: [], briefing: nil)
        #expect(dossier.province.name == "Bavaria")
        #expect(dossier.province.morale == 62)
        #expect(dossier.province.terrain == .plains)
        #expect(dossier.province.produces == .metal)
        #expect(dossier.province.provenance == .observed)
        #expect(dossier.province.observedAt == at)
        #expect(dossier.buildings.map(\.name) == ["Industry", "Fortification"])
        #expect(dossier.buildings.map(\.level) == [2, 3])
    }

    @Test func dossierNamesOnlyOpenOrdersThatNameTheProvince() {
        let target = province(name: "Bavaria")
        let dossier = ProvinceDossier.build(
            province: target,
            orders: [
                order("Garrison Bavaria", ["Bavaria"], .pending),
                order("Industry upgrade", ["Bavaria"], .approved),
                order("Research Infantry", [], .pending),
                order("Garrison Bavaria again", ["Bavaria"], .completed),
                order("Hold Saxony", ["Saxony"], .pending),
                order("Reinforce the Bavaria line", [], .inProgress),
            ],
            briefing: nil
        )
        #expect(dossier.openOrders.map(\.title) == [
            "Garrison Bavaria", "Industry upgrade", "Reinforce the Bavaria line",
        ])
    }

    @Test func dossierNamesFindingsByEvidenceOrName() {
        let target = province(name: "Bavaria")
        let cited = Finding(
            department: .industry,
            title: "Industry at level 2",
            detail: "A building in a province.",
            severity: .caution,
            confidence: 0.7,
            evidence: [target.id]
        )
        let named = Finding(
            department: .army,
            title: "Capital Bavaria appears ungarrisoned",
            detail: "No friendly army was recorded.",
            severity: .caution,
            confidence: 0.55,
            evidence: []
        )
        let other = Finding(
            department: .research,
            title: "Infantry is still at level 2",
            detail: "Research is available.",
            severity: .caution,
            confidence: 0.7,
            evidence: []
        )
        let briefing = Briefing(
            campaignID: UUID(), generatedAt: Date(), findings: [cited, named, other],
            conflicts: [], priorities: [], nationalStatus: .caution,
            evidenceQuality: Briefing.EvidenceQuality(observed: 1, estimated: 0, unreadable: 0)
        )
        let dossier = ProvinceDossier.build(province: target, orders: [], briefing: briefing)
        #expect(dossier.findings.count == 2)
        #expect(dossier.findings.contains { $0.title.contains("Industry at level 2") })
        #expect(dossier.findings.contains { $0.title.contains("ungarrisoned") })
        #expect(dossier.briefingAt == briefing.generatedAt)
    }

    @Test func dossierWithoutABriefingOrFindingsIsHonest() {
        let target = province(name: "Bavaria")
        let withoutBriefing = ProvinceDossier.build(province: target, orders: [], briefing: nil)
        #expect(withoutBriefing.briefingAt == nil)
        #expect(withoutBriefing.findings.isEmpty)

        let briefing = Briefing(
            campaignID: UUID(), generatedAt: Date(), findings: [], conflicts: [], priorities: [],
            nationalStatus: .sound,
            evidenceQuality: Briefing.EvidenceQuality(observed: 0, estimated: 0, unreadable: 0)
        )
        let withEmptyBriefing = ProvinceDossier.build(province: target, orders: [], briefing: briefing)
        #expect(withEmptyBriefing.briefingAt == briefing.generatedAt)
        #expect(withEmptyBriefing.findings.isEmpty)
        #expect(withEmptyBriefing.buildings.isEmpty)
        #expect(withEmptyBriefing.openOrders.isEmpty)
    }
}
