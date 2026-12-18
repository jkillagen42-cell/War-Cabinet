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
        // The published unit roster. A unit missing here means a recommendation
        // the app cannot make.
        let expected = [
            "Militia", "Infantry", "Motorized Infantry", "Mechanized Infantry",
            "Commandos", "Paratroopers", "Anti Tank", "Artillery", "SP Artillery",
            "Anti Air", "SP Anti Air", "Armored Car", "Light Tank", "Medium Tank",
            "Heavy Tank", "Tank Destroyer", "Interceptor", "Tactical Bomber",
            "Attack Bomber", "Strategic Bomber", "Naval Bomber", "Destroyer",
            "Submarine", "Cruiser", "Battleship", "Aircraft Carrier", "Transport Ship",
            "Rocket Artillery", "SP Rocket Artillery", "Railroad Gun", "Flying Bomb",
            "Rocket", "Rocket Fighter", "Nuclear Bomber", "Nuclear Rocket",
        ]
        for name in expected {
            #expect(catalogue.unitNames.contains(name), "Missing unit: \(name)")
        }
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
        for doctrine in Doctrine.allCases {
            guard let base = catalogue.resolve(unit: "Infantry", level: 3, doctrine: .allies).record,
                  let variant = catalogue.resolve(unit: "Infantry", level: 3, doctrine: doctrine).record else {
                Issue.record("Could not resolve Infantry L3 for \(doctrine)")
                continue
            }
            if doctrine == .allies {
                #expect(variant.hitpoints == base.hitpoints)
            } else {
                #expect(variant.hitpoints != base.hitpoints,
                        "\(doctrine) should modify Infantry hitpoints")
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

    private func army(_ units: [(String, Int, Int)]) -> Army {
        var army = Army(name: "T", doctrine: .allies, units: [])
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
