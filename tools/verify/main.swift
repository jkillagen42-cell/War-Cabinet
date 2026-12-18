// A command-line harness that runs the engine's logic outside a simulator.
//
// The build Mac has no simulator devices, so the XCTest suite cannot be
// executed there; this binary compiles the platform-independent sources and
// runs the same assertions against them. It is not a substitute for the test
// suite — it is how the logic was checked in an environment that could run it.

import Foundation
import CoreGraphics

var checks = 0
var failures = 0

func check(_ condition: Bool, _ message: String = "", line: Int = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("  FAIL line \(line): \(message)")
    }
}

func section(_ name: String) {
    print("• \(name)")
}

// MARK: Catalogue

section("Catalogue")

let catalogue = UnitCatalogue.shared
if let path = CommandLine.arguments.dropFirst().first,
   let text = try? String(contentsOfFile: path, encoding: .utf8) {
    do { try catalogue.ingest(text) } catch { print("  ingest failed: \(error)") }
}

// The bundle is absent in a command-line harness, so loadError is expected to
// be set here before ingest() runs. What matters is that the catalogue loaded.
check(catalogue.records.count == 174, "expected 174 records, got \(catalogue.records.count)")
check(catalogue.unitNames.count == 38, "expected 38 unit types, got \(catalogue.unitNames.count)")

for category in UnitCategory.allCases {
    check(catalogue.records(in: category).count > 0, "no records in \(category.rawValue)")
}

var resolved = 0
var resolutionFailures: [String] = []
for unit in catalogue.unitNames {
    for level in catalogue.describedLevels(of: unit) {
        for doctrine in Doctrine.allCases {
            switch catalogue.resolve(unit: unit, level: level, doctrine: doctrine) {
            case .found(let record):
                if record.hitpoints <= 0 { resolutionFailures.append("no hp \(unit) L\(level)") }
                resolved += 1
            case .unknownUnit(let name):
                resolutionFailures.append("unknown \(name)")
            case .levelNotPublished(let name, _):
                resolutionFailures.append("missing level \(name) L\(level)")
            }
        }
    }
}
check(resolutionFailures.isEmpty, "resolution failures: \(resolutionFailures.prefix(5))")
check(resolved > 600, "resolved set too small: \(resolved)")
print("  resolved \(resolved) unit/level/doctrine combinations")

var alliesObserved = true
var derivedEstimated = true
for unit in catalogue.unitNames {
    for level in catalogue.describedLevels(of: unit) {
        if let record = catalogue.resolve(unit: unit, level: level, doctrine: .allies).record,
           record.provenance != .observed { alliesObserved = false }
        for doctrine in [Doctrine.axis, .comintern, .panAsian] {
            if let record = catalogue.resolve(unit: unit, level: level, doctrine: doctrine).record,
               record.provenance != .estimated { derivedEstimated = false }
        }
    }
}
check(alliesObserved, "Allies records must be observed")
check(derivedEstimated, "Derived doctrines must be estimated")

var monotonic = true
for unit in catalogue.unitNames {
    let levels = catalogue.describedLevels(of: unit)
    let records = levels.compactMap { catalogue.resolve(unit: unit, level: $0, doctrine: .allies).record }
    guard records.count == levels.count else { continue }
    for index in 1..<records.count where records[index].hitpoints < records[index - 1].hitpoints {
        monotonic = false
    }
}
check(monotonic, "Hitpoints should not fall as level rises")

var noAttack = 0
for record in catalogue.records {
    let total = ArmorClass.allCases.reduce(0.0) { $0 + record.combat[$1].attack }
    if total <= 0 { noAttack += 1 }
}
check(noAttack == 0, "\(noAttack) records with no attack values")

if case .unknownUnit = catalogue.resolve(unit: "Nonexistent Tank", level: 1, doctrine: .allies) {
    check(true)
} else {
    check(false, "unknown unit must not resolve")
}
if case .levelNotPublished = catalogue.resolve(unit: "Infantry", level: 99, doctrine: .allies) {
    check(true)
} else {
    check(false, "unpublished level must not resolve")
}

check(catalogue.categoryOf("Infantry") == .infantry, "category lookup infantry")
check(catalogue.categoryOf("Heavy Tank") == .tanks, "category lookup tanks")
check(catalogue.categoryOf("Battleship") == .naval, "category lookup naval")
check(catalogue.categoryOf("Interceptor") == .aircraft, "category lookup aircraft")
check(catalogue.categoryOf("Not A Unit") == nil, "category lookup unknown")

// MARK: Combat engine

section("Combat engine")

func makeArmy(_ units: [(String, Int, Int)], core: Bool = false, fortification: Double = 0) -> Army {
    var army = Army(name: "Test", doctrine: .allies, units: [], terrain: .plains,
                    inCoreProvince: core, fortificationReduction: fortification)
    army.units = units.map { ArmyUnit(unit: $0.0, level: $0.1, count: $0.2) }
    return army
}

do {
    let army = makeArmy([("Infantry", 3, 10)])
    let result = CombatEngine.resolve(attacker: army, defender: army, stance: .mutual, seed: 42)
    check(result.exchangeCount > 0, "exchanges should be positive")
    check(result.rounds.count == result.exchangeCount, "rounds should match exchanges")
}

do {
    let attacker = makeArmy([("Infantry", 3, 12)])
    let defender = makeArmy([("Militia", 2, 8)])
    let a = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 7)
    let b = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 7)
    check(a.exchangeCount == b.exchangeCount, "seeded runs should match")
    check(a.attackerAfter.counts == b.attackerAfter.counts, "seeded attacker counts should match")
    check(a.defenderAfter.counts == b.defenderAfter.counts, "seeded defender counts should match")
}

do {
    // The ±20% roll is 40% wide, so at over twenty seeds the outcome of an
    // even fight must not be identical every time. The measure is the pair of
    // surviving unit counts plus the length of the fight.
    var outcomes = Set<String>()
    let attacker = makeArmy([("Infantry", 3, 10)])
    let defender = makeArmy([("Infantry", 3, 10)])
    for seed in UInt64(1)...20 {
        let result = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: seed)
        outcomes.insert("\(result.attackerAfter.totalUnits)-\(result.defenderAfter.totalUnits)-\(result.exchangeCount)")
    }
    check(outcomes.count > 1, "the ±20% roll should vary outcomes across seeds (only \(outcomes))")
}

do {
    let attacker = makeArmy([("Heavy Tank", 4, 40)])
    let defender = makeArmy([("Militia", 1, 2)])
    var wins = 0
    for seed in UInt64(1)...10 where CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: seed).attackerWon {
        wins += 1
    }
    check(wins >= 9, "40 heavy tanks should beat 2 militia (wins: \(wins))")
}

do {
    let attacker = makeArmy([("Militia", 1, 2)])
    let defender = makeArmy([("Heavy Tank", 4, 40)])
    var losses = 0
    for seed in UInt64(1)...10 {
        if !CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: seed).attackerWon {
            losses += 1
        }
    }
    check(losses >= 9, "2 militia should lose to 40 heavy tanks (losses: \(losses))")
}

do {
    let attacker = makeArmy([("Infantry", 4, 20)])
    let open = makeArmy([("Infantry", 3, 10)])
    let fortified = makeArmy([("Infantry", 3, 10)], fortification: 0.5)
    var openLosses = 0
    var fortifiedLosses = 0
    for seed in UInt64(1)...40 {
        let a = CombatEngine.resolve(attacker: attacker, defender: open, stance: .attackerOnly, seed: seed)
        openLosses += a.defenderBefore.totalUnits - a.defenderAfter.totalUnits
        let b = CombatEngine.resolve(attacker: attacker, defender: fortified, stance: .attackerOnly, seed: seed)
        fortifiedLosses += b.defenderBefore.totalUnits - b.defenderAfter.totalUnits
    }
    check(fortifiedLosses <= openLosses, "fortification should reduce losses (\(fortifiedLosses) vs \(openLosses))")
}

do {
    let plain = makeArmy([("Infantry", 4, 10)], core: false)
    let core = makeArmy([("Infantry", 4, 10)], core: true)
    let p = DamageCalculator.potential(for: plain).attack(against: .unarmored)
    let c = DamageCalculator.potential(for: core).attack(against: .unarmored)
    check(c > p, "core province should raise damage potential (\(c) vs \(p))")
}

check(abs(DamageCalculator.healthEfficiency(1.0) - 1.0) < 0.0001, "health efficiency at full")
check(abs(DamageCalculator.healthEfficiency(0.0) - 0.2) < 0.0001, "health efficiency at zero")
check(abs(DamageCalculator.healthEfficiency(0.5) - 0.6) < 0.0001, "health efficiency at half")

do {
    let big = DamageCalculator.potential(for: makeArmy([("Infantry", 3, 30)]))
    let small = DamageCalculator.potential(for: makeArmy([("Infantry", 3, 10)]))
    check((big.attackEfficiency[.unarmored] ?? 0) < 0.5, "30 units should be well below full efficiency")
    check(abs((small.attackEfficiency[.unarmored] ?? 0) - 1.0) < 0.0001, "10 units at full efficiency")
}

do {
    let uniform = DamageCalculator.potential(for: makeArmy([("Infantry", 3, 30)]))
    let mixed = DamageCalculator.potential(for: makeArmy([
        ("Infantry", 3, 10), ("Light Tank", 3, 10), ("Anti Tank", 3, 10),
    ]))
    check((mixed.attackEfficiency[.unarmored] ?? 0) > (uniform.attackEfficiency[.unarmored] ?? 0),
          "mixed composition should raise efficiency")
}

check(CombatStance.airPatrol.damageMultiplier == 0.5, "air patrol halves damage")
check(CombatStance.airPatrol.intervalMinutes == 15, "air patrol uses 15 minute intervals")
check(CombatStance.mutual.intervalMinutes == 30, "melee uses 30 minute intervals")

do {
    let army = makeArmy([("Infantry", 3, 10), ("Light Tank", 3, 10), ("Heavy Tank", 3, 5)])
    let state = CombatEngine.initialState(for: army)
    let composition = CombatEngine.composition(of: state, army: army)
    let total = composition.values.reduce(0, +)
    check(abs(total - 1.0) < 0.0001, "composition shares should sum to 1")
    check(composition.keys.contains(.unarmored), "unarmored share")
    check(composition.keys.contains(.lightArmor), "light armour share")
    check(composition.keys.contains(.heavyArmor), "heavy armour share")
}

do {
    var army = makeArmy([("Infantry", 2, 5)])
    army.units[0].healthFraction = 0.5
    let state = CombatEngine.initialState(for: army)
    check(state.counts == [5], "initial counts")
    check(state.maxHitpoints[0] == 20 * 5, "initial max hitpoints")
    check(state.hitpoints[0] == 20 * 5 * 0.5, "initial hitpoints")
}

do {
    let attacker = makeArmy([("Heavy Tank", 4, 50)])
    let defender = makeArmy([("Militia", 1, 1)])
    let result = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 3)
    check(result.defenderAfter.isDestroyed, "defender should be destroyed")
}

do {
    let attacker = makeArmy([("Infantry", 3, 10)])
    let defender = makeArmy([("Infantry", 3, 10)])
    let result = CombatEngine.resolve(attacker: attacker, defender: defender, stance: .mutual, seed: 11)
    check(result.durationMinutes == Double(result.exchangeCount) * 30, "duration should follow interval")
}

do {
    var random = SeededRandom(seed: 12345)
    var inRange = true
    for _ in 0..<500 {
        let value = random.unit()
        if value < 0 || value >= 1 { inRange = false }
    }
    check(inRange, "seeded random should stay in range")
}

do {
    var a = SeededRandom(seed: 777)
    var b = SeededRandom(seed: 777)
    var same = true
    for _ in 0..<50 where a.next() != b.next() { same = false }
    check(same, "seeded random should be reproducible")
}

do {
    var random = SeededRandom(seed: 0)
    let first = random.next()
    let second = random.next()
    check(first != 0 && first != second, "zero seed must not stick")
}

// MARK: Simulation

section("Simulation")

func simArmy(_ units: [(String, Int, Int)]) -> Army { makeArmy(units) }

do {
    let result = CombatSimulator.run(
        attacker: simArmy([("Infantry", 3, 20)]),
        defender: simArmy([("Infantry", 3, 10)]),
        stance: .mutual,
        iterations: 100
    )
    check(result.iterations == 100, "iteration count")
    let total = result.winProbability + result.lossProbability + result.drawProbability
    check(abs(total - 1.0) < 0.01, "probabilities should sum to 1, got \(total)")
    check(result.winProbability >= 0 && result.winProbability <= 1, "probability in range")
}

do {
    let attacker = simArmy([("Infantry", 3, 15)])
    let defender = simArmy([("Militia", 2, 10)])
    let a = CombatSimulator.run(attacker: attacker, defender: defender, stance: .mutual, iterations: 50, seed: 99)
    let b = CombatSimulator.run(attacker: attacker, defender: defender, stance: .mutual, iterations: 50, seed: 99)
    check(a.attackerWins == b.attackerWins, "simulation should be reproducible")
    check(a.defenderWins == b.defenderWins, "simulation should be reproducible")
}

do {
    let strong = CombatSimulator.run(
        attacker: simArmy([("Heavy Tank", 4, 30)]),
        defender: simArmy([("Infantry", 1, 5)]),
        stance: .mutual,
        iterations: 100
    )
    check(strong.winProbability > 0.9, "a strong army should win (>0.9), got \(strong.winProbability)")
}

do {
    let weak = CombatSimulator.run(
        attacker: simArmy([("Militia", 1, 3)]),
        defender: simArmy([("Heavy Tank", 4, 30)]),
        stance: .mutual,
        iterations: 100
    )
    check(weak.winProbability < 0.1, "a weak army should lose (<0.1), got \(weak.winProbability)")
}

do {
    let result = CombatSimulator.run(
        attacker: simArmy([("Infantry", 3, 20)]),
        defender: simArmy([("Infantry", 3, 20)]),
        stance: .mutual,
        iterations: 120
    )
    check(result.attackerLossLow <= result.attackerLossHigh, "loss band brackets")
}

do {
    let result = CombatSimulator.run(
        attacker: simArmy([("Heavy Tank", 4, 50)]),
        defender: simArmy([("Militia", 1, 1)]),
        stance: .mutual,
        iterations: 50
    )
    check(!result.verdict.lowercased().contains("guarantee"), "verdict must not claim certainty")
    check(!result.certaintyNote.isEmpty, "certainty note must not be empty")
    check(!result.certaintyNote.lowercased().contains("guaranteed win"), "note must not claim certainty")
}

check(CombatSimulator.iterationBudget(requested: 5000, respectThermalState: false) == 5000, "budget without thermal")
check(CombatSimulator.iterationBudget(requested: 5000, respectThermalState: true) <= 5000, "budget with thermal")

do {
    let defender = simArmy([("Infantry", 2, 10)])
    let ranked = CombatSimulator.compareCompositions(
        candidates: [simArmy([("Militia", 1, 5)]), simArmy([("Heavy Tank", 4, 20)])],
        defender: defender,
        stance: .mutual,
        iterations: 60
    )
    check((ranked.first?.result.winProbability ?? 0) >= (ranked.last?.result.winProbability ?? 0), "ranking order")
}

do {
    let defender = simArmy([("Infantry", 2, 10)])
    let candidates = [simArmy([("Militia", 1, 5)]), simArmy([("Heavy Tank", 4, 20)])]

    let first = CombatSimulator.compareCompositions(
        candidates: candidates, defender: defender, stance: .mutual, iterations: 60, seed: 4242
    )
    let second = CombatSimulator.compareCompositions(
        candidates: candidates, defender: defender, stance: .mutual, iterations: 60, seed: 4242
    )
    check(first.count == 2, "comparison holds both candidates")
    check(first.map(\.result.winProbability) == second.map(\.result.winProbability), "comparison repeats from the same seed")
    check(first.map(\.result.attackerLossLow) == second.map(\.result.attackerLossLow), "loss band repeats from the same seed")
    check(first.map(\.result.attackerLossHigh) == second.map(\.result.attackerLossHigh), "loss band high repeats")
    check(first.map(\.result.expectedAttackerSurvivors) == second.map(\.result.expectedAttackerSurvivors), "survivors repeat from the same seed")

    let defaulted = CombatSimulator.compareCompositions(
        candidates: candidates, defender: defender, stance: .mutual, iterations: 60
    )
    check(CombatSimulator.comparisonSeed == 0x5EED, "the comparison seed is fixed")
    check(defaulted.map(\.result.winProbability) == first.map(\.result.winProbability),
          "seeded comparison matches the fixed default seed")

    for entry in first {
        check(entry.result.iterations == 60, "every candidate ran at the same budget")
        check(entry.result.attackerLossLow <= entry.result.attackerLossHigh, "each candidate has a loss band")
        check(entry.result.expectedAttackerSurvivors >= 0 && entry.result.expectedAttackerSurvivors <= Double(entry.army.totalUnits), "each candidate has surviving units")
        check(entry.result.expectedDefenderSurvivors >= 0 && entry.result.expectedDefenderSurvivors <= Double(defender.totalUnits), "the defender's survivors are bounded")
    }
    check(first.first?.army == candidates[1], "the stronger composition ranks first")
}

do {
    var first = simArmy([("Heavy Tank", 4, 20)])
    first.name = "First"
    var second = simArmy([("Heavy Tank", 4, 20)])
    second.name = "Second"
    let ranked = CombatSimulator.compareCompositions(
        candidates: [first, second], defender: simArmy([("Infantry", 2, 10)]), stance: .mutual, iterations: 40
    )
    check(ranked.map(\.army.name) == ["First", "Second"], "ties keep the given order")
}

// MARK: Panel classification

section("Panel classification")

func tokens(_ strings: [String]) -> [RecognisedText] {
    strings.enumerated().map { index, value in
        RecognisedText(
            text: value,
            boundingBox: CGRect(x: 0, y: 1.0 - Double(index) * 0.05, width: 1, height: 0.05),
            confidence: 0.9
        )
    }
}

check(PanelClassifier.classify(tokens(["Food", "Goods", "Metal", "Oil", "Rare Materials", "Manpower"])).kind == .resourceBar, "resource bar")
check(PanelClassifier.classify(tokens(["Damage Potential", "Damage Efficiency", "Protection", "Vs Unarmored", "Vs Heavy Armor"])).kind == .armyInfo, "army info")
check(PanelClassifier.classify(tokens(["Espionage", "Spies", "Agents", "Report"])).kind == .espionageReport, "espionage")
check(PanelClassifier.classify(tokens(["Diplomacy", "Coalition", "Right of Way", "Shared Intelligence"])).kind == .diplomacy, "diplomacy")
check(PanelClassifier.classify(tokens(["Research", "Technology", "Blueprint", "Day of Availability"])).kind == .researchTree, "research")
check(PanelClassifier.classify(tokens(["Market", "Offer", "Sell", "Buy", "Price"])).kind == .market, "market")
check(PanelClassifier.classify(tokens(["hello world", "nothing relevant here"])).kind == .unknown, "unknown content")
check(PanelClassifier.classify([]).kind == .unknown, "empty text")

var hintsPresent = true
for kind in PanelKind.allCases where kind.captureHint.isEmpty { hintsPresent = false }
check(hintsPresent, "all panel kinds should have capture hints")

// MARK: Extraction

section("Extraction")

check(PanelExtractor.parseCompactNumber("12") == 12, "parse 12")
check(PanelExtractor.parseCompactNumber("1.2k") == 1200, "parse 1.2k")
check(PanelExtractor.parseCompactNumber("2.5k") == 2500, "parse 2.5k")
check(PanelExtractor.parseCompactNumber("1,200") == 1200, "parse 1,200")
check(PanelExtractor.parseCompactNumber("1.5M") == 1_500_000, "parse 1.5M")
check(PanelExtractor.parseCompactNumber("abc") == nil, "parse abc")
check(PanelExtractor.parseCompactNumber("") == nil, "parse empty")

check(PanelExtractor.extractIntegers(from: "12 units") == [12], "extract 12 units")
check(PanelExtractor.extractIntegers(from: "L2 8") == [2, 8], "extract L2 8")
check(PanelExtractor.extractIntegers(from: "none") == [], "extract none")

check(PanelExtractor.firstPercentage(in: "62%") == 62, "percentage 62%")
check(PanelExtractor.firstPercentage(in: "100 %") == 100, "percentage 100 %")
check(PanelExtractor.firstPercentage(in: "62") == nil, "no percentage")

check(PanelExtractor.parseDurationIn(text: "2h 30m") == 9000, "duration 2h 30m")
check(PanelExtractor.parseDurationIn(text: "45m") == 2700, "duration 45m")
check(PanelExtractor.parseDurationIn(text: "1d") == 86_400, "duration 1d")
check(PanelExtractor.parseDurationIn(text: "nothing") == nil, "duration nothing")

do {
    let result = PanelExtractor.extract(
        from: tokens(["Food", "1.2k", "Goods", "800", "Metal", "500"]),
        panel: .resourceBar,
        doctrine: .allies
    )
    check(result.economy != nil, "resource bar economy")
    check(result.economy?.stock(.food) == 1200, "food stock")
    check(result.economy?.stock(.goods) == 800, "goods stock")
    check(result.economy?.provenance == .observed, "economy provenance")
    check(result.recordCount == 1, "record count")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Food", "Goods"]),
        panel: .resourceBar,
        doctrine: .allies
    )
    check(result.economy == nil, "resource bar without figures")
    check(!result.unreadableFields.isEmpty, "unreadable should be reported")
}

do {
    let result = PanelExtractor.extract(from: tokens(["Bavaria", "Morale", "62%"]), panel: .province, doctrine: .allies)
    check(result.provinces.count == 1, "province count")
    check(result.provinces.first?.morale == 62, "province morale")
}

do {
    let result = PanelExtractor.extract(from: tokens(["Bavaria", "Some text"]), panel: .province, doctrine: .allies)
    check(result.provinces.isEmpty, "province without morale must not be invented")
    check(!result.unreadableFields.isEmpty, "province unreadable should be reported")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Infantry", "12", "Light Tank", "8"]),
        panel: .armyComposition,
        doctrine: .allies
    )
    check(result.armies.count == 1, "army count")
    let units = result.armies.first?.units ?? []
    check(units.count == 2, "unit count")
    check(units.contains { $0.unit == "Infantry" && $0.count == 12 }, "infantry 12")
    check(units.contains { $0.unit == "Light Tank" && $0.count == 8 }, "light tank 8")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Infantry", "Light Tank"]),
        panel: .armyComposition,
        doctrine: .allies
    )
    check(result.armies.isEmpty, "units without counts must not be invented")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Bavaria", "North Sea", "42"]),
        panel: .mainMap,
        doctrine: .allies
    )
    check(result.isEmpty, "map frames record nothing")
    check(!result.unreadableFields.isEmpty, "map frames should say why")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Research", "Technology"]),
        panel: .researchTree,
        doctrine: .allies
    )
    check(result.isEmpty, "unextracted panels record nothing")
    check(!result.unreadableFields.isEmpty, "unextracted panels should say so")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Espionage report", "Reveals all armies of the target country in adjacent provinces"]),
        panel: .espionageReport,
        doctrine: .allies
    )
    check(result.intel.count == 1, "espionage intel count")
    check(result.intel.first?.isConfirmed == true, "espionage report is confirmed")
    check(result.intel.first?.source == .espionageReport, "espionage source")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Infantry", "Level 3", "Day of availability 12", "f1200,o800"]),
        panel: .researchTree,
        doctrine: .allies
    )
    check(result.research.count == 1, "research entry recorded")
    let entry = result.research.first
    check(entry?.unit == "Infantry", "research unit")
    check(entry?.level == 3, "research level")
    check(entry?.dayOfAvailability == 12, "research day of availability")
    check(entry?.cost[.food] == 1200 && entry?.cost[.oil] == 800, "research cost")
    check(entry?.provenance == .observed, "research provenance")
    check(result.recordCount == 1, "research record count")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Infantry", "Level 3", "f1200,o800"]),
        panel: .researchTree,
        doctrine: .allies
    )
    check(result.research.isEmpty, "research entry without a day is not recorded")
    check(!result.unreadableFields.isEmpty, "research entry without a day says why")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Germany", "War", "France", "Coalition", "Italy", "Shared Intelligence"]),
        panel: .diplomacy,
        doctrine: .allies
    )
    check(result.diplomacy.count == 3, "diplomacy entries recorded")
    check(result.diplomacy.contains { $0.nation == "Germany" && $0.relation == .war && $0.provenance == .observed }, "diplomacy war")
    check(result.diplomacy.contains { $0.nation == "France" && $0.relation == .coalition }, "diplomacy coalition")
    check(result.diplomacy.contains { $0.nation == "Italy" && $0.relation == .sharedIntelligence }, "diplomacy shared intelligence")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["War"]),
        panel: .diplomacy,
        doctrine: .allies
    )
    check(result.diplomacy.isEmpty, "diplomacy relation without a nation is not recorded")
    check(!result.unreadableFields.isEmpty, "diplomacy relation without a nation says why")
}

do {
    var campaign = Campaign(name: "Observed")
    campaign.nation.dayOfGame = 10
    campaign.research = [ResearchEntry(unit: "Infantry", level: 3, dayOfAvailability: 8, cost: [.food: 1200], provenance: .observed, observedAt: Date())]
    campaign.diplomacy = [DiplomacyEntry(nation: "Germany", relation: .war, provenance: .observed, observedAt: Date())]

    let research = ResearchAdvisor.findings(for: campaign)
    check(research.contains { $0.title.contains("available to research") && $0.severity == .caution }, "research advisor advises from observation")
    let diplomacy = DiplomacyAdvisor.findings(for: campaign)
    check(diplomacy.contains { $0.title == "At war with Germany" && $0.severity == .critical }, "diplomacy advisor advises from observation")
    let briefing = Cabinet.convene(on: campaign)
    check(briefing.evidenceQuality.observed > 0, "cabinet counts observation provenance")
}

// MARK: Market panel

section("Market")

do {
    let result = PanelExtractor.extract(
        from: tokens(["Food", "10,000", "1,200", "Buy"]),
        panel: .market,
        doctrine: .allies
    )
    check(result.market.count == 1, "market offer recorded")
    let offer = result.market.first
    check(offer?.resource == .food, "market offer resource")
    check(offer?.quantity == 10_000, "market offer quantity")
    check(offer?.price == 1_200, "market offer price")
    check(offer?.direction == .buy, "market offer direction")
    check(offer?.provenance == .observed, "market offer provenance")
    check(result.recordCount == 1, "market record count")
}

do {
    let result = PanelExtractor.extract(
        from: tokens([
            "Food", "10,000", "1,200", "Buy",
            "Metal", "5,000", "900", "Sell",
        ]),
        panel: .market,
        doctrine: .allies
    )
    check(result.market.count == 2, "market offers separate at the next resource name")
    check(result.market.contains { $0.resource == .metal && $0.direction == .sell && $0.quantity == 5_000 && $0.price == 900 }, "market metal sell offer")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Food", "10,000", "Buy"]),
        panel: .market,
        doctrine: .allies
    )
    check(result.market.isEmpty, "market offer without a price is not recorded")
    check(result.unreadableFields.contains { $0.contains("Food") && $0.contains("price") }, "market offer without a price says why")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Food", "10,000", "1,200"]),
        panel: .market,
        doctrine: .allies
    )
    check(result.market.isEmpty, "market offer without a direction is not recorded")
    check(result.unreadableFields.contains { $0.contains("Food") && $0.contains("direction") }, "market offer without a direction says why")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Sell 10,000 Food for 1,200 Money"]),
        panel: .market,
        doctrine: .allies
    )
    check(result.market.count == 1, "inline market row recorded")
    check(result.market.first?.quantity == 10_000 && result.market.first?.price == 1_200 && result.market.first?.direction == .sell, "inline market row figures")
}

do {
    let result = PanelExtractor.extract(
        from: tokens(["Market", "Offer", "Sell", "Buy", "Price"]),
        panel: .market,
        doctrine: .allies
    )
    check(result.market.isEmpty && result.isEmpty, "market with no offers records nothing")
    check(!result.unreadableFields.isEmpty, "market with no offers says why")
}

do {
    var campaign = Campaign(name: "Market")
    campaign.nation.dayOfGame = 10
    campaign.economy = EconomySnapshot(
        stock: [.food: 400, .metal: 9_000, .goods: 9_000, .oil: 9_000, .rareMaterials: 9_000],
        hourlyIncome: [.food: 100, .metal: 100, .goods: 100, .oil: 100, .rareMaterials: 100],
        provenance: .observed, observedAt: Date()
    )
    campaign.market = [
        MarketOffer(resource: .food, quantity: 10_000, price: 1_200, direction: .buy, provenance: .observed, observedAt: Date()),
        MarketOffer(resource: .metal, quantity: 5_000, price: 900, direction: .sell, provenance: .observed, observedAt: Date()),
    ]
    let production = ProductionAdvisor.findings(for: campaign)
    check(production.contains { $0.title.contains("Buy Food on the market") && $0.severity == .caution && $0.proposal?.dedupeKey == "market.buy.food" }, "production advisor advises buying from a real offer")
    check(production.contains { $0.title.contains("Buy Food on the market") && $0.detail.contains("10.0k") && $0.detail.contains("1.2k") }, "production advisor names the offer's figures")
    let logistics = LogisticsAdvisor.findings(for: campaign)
    check(logistics.contains { $0.title.contains("Sell surplus Metal on the market") && $0.severity == .sound && $0.proposal?.dedupeKey == "market.sell.metal" }, "logistics advisor advises selling from a real offer")
    let briefing = Cabinet.convene(on: campaign)
    check(briefing.evidenceQuality.observed >= 2, "cabinet counts market provenance")

    var noMarket = campaign
    noMarket.market = []
    check(!ProductionAdvisor.findings(for: noMarket).contains { $0.title.contains("market") }, "no market offers means no production market advice")
    check(!LogisticsAdvisor.findings(for: noMarket).contains { $0.title.contains("market") }, "no market offers means no logistics market advice")
}

// MARK: Fingerprints

section("Fingerprints")

func grayImage(_ gray: UInt8) -> CGImage? {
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

do {
    if let a = grayImage(128), let b = grayImage(128),
       let hashA = FrameFingerprint(image: a), let hashB = FrameFingerprint(image: b) {
        check(hashA == hashB, "identical frames should hash identically")
        check(hashA.distance(to: hashB) == 0, "identical frames should have zero distance")
        check(hashA.isSameScreen(as: hashB), "identical frames are the same screen")
    } else {
        check(false, "could not build test images")
    }
}

do {
    var cache = FingerprintCache()
    let fingerprint = FrameFingerprint(value: 0xABCD_1234)
    let first = cache.shouldProcess(fingerprint)
    let second = cache.shouldProcess(fingerprint)
    check(first && !second, "the same frame must not be processed twice")
}

do {
    var cache = FingerprintCache()
    let first = cache.shouldProcess(FrameFingerprint(value: 0x0000_0000))
    let second = cache.shouldProcess(FrameFingerprint(value: 0xFFFF_FFFF))
    check(first && second, "different frames should be processed")
}

do {
    var cache = FingerprintCache()
    let fingerprint = FrameFingerprint(value: 0x1234)
    _ = cache.shouldProcess(fingerprint)
    cache.reset()
    let after = cache.shouldProcess(fingerprint)
    check(after, "reset should clear the cache")
}

do {
    let a = FrameFingerprint(value: 0b1010)
    let b = FrameFingerprint(value: 0b0101)
    check(a.distance(to: b) == b.distance(to: a), "hamming distance is symmetric")
    check(a.distance(to: b) == 4, "hamming distance value")
}

do {
    // Spread the fillers far apart so none of them is mistaken for another
    // under the same-screen tolerance.
    var cache = FingerprintCache(capacity: 4)
    let pattern: UInt64 = 0x0F0F_0F0F_0F0F_0F0F
    for index in 1...10 {
        _ = cache.shouldProcess(FrameFingerprint(value: UInt64(index) * pattern))
    }
    let oldest = cache.shouldProcess(FrameFingerprint(value: 0))
    check(oldest, "oldest should have been evicted")
}

// MARK: Orders

section("Orders")

do {
    let order = Order(title: "Test", department: .army, objective: "Do the thing", dedupeKey: "test.1")
    check(order.status == .pending, "new order is pending")
    check(order.commanderNote == nil, "no note on a new order")
    check(order.campaignID == nil, "no campaign on a new order")
}

check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: 5).confidence == 1.0, "confidence clamped high")
check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: -2).confidence == 0.0, "confidence clamped low")
check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: 0.2).confidenceBand == .low, "band low")
check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: 0.55).confidenceBand == .moderate, "band moderate")
check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", confidence: 0.9).confidenceBand == .high, "band high")

do {
    var order = Order(title: "T", department: .army, objective: "O", dedupeKey: "k")
    order.expiresAt = Date().addingTimeInterval(-60)
    check(order.isExpired(), "expired order is detected")
    order.expiresAt = Date().addingTimeInterval(60)
    check(!order.isExpired(), "live order is not expired")
    order.expiresAt = nil
    check(!order.isExpired(), "order without expiry is not expired")
}

check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", estimatedMinutes: 0).estimatedDuration == "Immediate", "duration immediate")
check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", estimatedMinutes: 45).estimatedDuration == "45m", "duration 45m")
check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", estimatedMinutes: 120).estimatedDuration == "2h", "duration 2h")
check(Order(title: "T", department: .army, objective: "O", dedupeKey: "k", estimatedMinutes: 150).estimatedDuration == "2h 30m", "duration 2h 30m")

check(OrderStatus.inboxSections.count == 8, "inbox sections")
var exclusive = true
for status in OrderStatus.allCases where status.isOpen && status.isDecided { exclusive = false }
check(exclusive, "open and decided are exclusive")

check(Department.allCases.count == 11, "department count")
check(Department.intelligence.canProposeOrders == false, "intelligence never proposes orders")
check(Department.army.canProposeOrders, "army can propose orders")

// MARK: Cabinet

section("Cabinet")

func sampleCampaign() -> Campaign {
    var campaign = Campaign(name: "Test Round")
    campaign.nation.dayOfGame = 10
    campaign.nation.doctrine = .allies
    campaign.provinces = [
        ProvinceRecord(name: "Bavaria", isCapital: true, isUrban: true, morale: 62,
                       produces: .food, terrain: .plains, buildings: [], isOwned: true,
                       provenance: .observed, observedAt: Date()),
        ProvinceRecord(name: "Saxony", isCapital: false, isUrban: true, morale: 30,
                       produces: .metal, terrain: .urban, buildings: [], isOwned: true,
                       provenance: .observed, observedAt: Date()),
    ]
    var army = ArmyRecord(name: "1st Army", owner: "Me", doctrine: .allies, isFriendly: true,
                          units: [ArmyUnit(unit: "Infantry", level: 2, count: 10)],
                          terrain: .plains, provinceName: "Saxony", destination: nil,
                          arrivalAt: nil, provenance: .observed, observedAt: Date())
    army.provinceName = "Saxony"
    campaign.armies = [army]
    return campaign
}

do {
    let briefing = Cabinet.convene(on: sampleCampaign())
    check(!briefing.findings.isEmpty, "cabinet should produce findings")
    check(briefing.findings.contains { $0.title.contains("Saxony") && $0.title.lowercased().contains("morale") }, "critical morale should be flagged")
    check(briefing.findings.contains { $0.department == .diplomacy }, "diplomacy should report")
    check(briefing.evidenceQuality.observed > 0, "evidence quality counted")
    check(briefing.nationalStatus == .critical || briefing.nationalStatus == .caution, "national status")
}

do {
    var campaign = sampleCampaign()
    campaign.objectives = []
    let briefing = Cabinet.convene(on: campaign)
    check(briefing.findings.contains { $0.title.contains("No campaign objective") }, "missing objectives flagged")
}

do {
    var campaign = sampleCampaign()
    campaign.objectives = ["Hold the line"]
    let briefing = Cabinet.convene(on: campaign)
    check(!briefing.findings.contains { $0.title.contains("No campaign objective") }, "objectives silence the warning")
}

do {
    let briefing = Cabinet.convene(on: Campaign(name: "Empty"))
    check(!briefing.findings.isEmpty, "even an empty campaign should produce a briefing")
    for conflict in briefing.conflicts {
        check(conflict.departments.count >= 2, "a conflict needs two departments")
        check(!conflict.resolution.isEmpty, "a conflict must come with a resolution")
    }
}

do {
    let briefing = Cabinet.convene(on: sampleCampaign())
    var settings = AppSettings.default
    settings.emergencyStopEngaged = true
    let drafted = Cabinet.draftOrders(from: briefing, existing: [], settings: settings)
    check(drafted.isEmpty, "no orders while the emergency stop is engaged")
}

do {
    let briefing = Cabinet.convene(on: sampleCampaign())
    let drafted = Cabinet.draftOrders(from: briefing, existing: [], settings: .default)
    check(!drafted.isEmpty, "drafting should produce orders")
    var ok = true
    for order in drafted {
        if order.objective.isEmpty || order.reasoning.isEmpty || order.risk.isEmpty { ok = false }
        if order.confidence < 0 || order.confidence > 1 { ok = false }
        if order.guidedSteps.isEmpty { ok = false }
        if order.expiresAt == nil { ok = false }
        if order.status != .pending { ok = false }
    }
    check(ok, "drafted orders should carry everything needed")

    let second = Cabinet.draftOrders(from: briefing, existing: drafted, settings: .default)
    check(second.isEmpty, "re-running the cabinet must not duplicate live orders")

    var rejected = drafted
    rejected[0].status = .rejected
    let third = Cabinet.draftOrders(from: briefing, existing: rejected, settings: .default)
    check(third.contains { $0.dedupeKey == rejected[0].dedupeKey }, "a rejected action may be proposed again")
}

do {
    let campaign = sampleCampaign()
    let a = Cabinet.convene(on: campaign)
    let b = Cabinet.convene(on: campaign)
    check(a.findings.count == b.findings.count, "briefing should be deterministic")
    check(a.nationalStatus == b.nationalStatus, "briefing status should be deterministic")
}

// MARK: Strategy rules

section("Strategy rules")

check(StrategyRules.worst([.sound, .caution]) == .caution, "worst sound/caution")
check(StrategyRules.worst([.caution, .critical]) == .critical, "worst caution/critical")
check(StrategyRules.worst([.sound, .unknown]) == .sound, "worst sound/unknown")
check(StrategyRules.worst([]) == .unknown, "worst empty")
check(StrategyRules.isFresh(Date()), "now is fresh")
check(!StrategyRules.isFresh(Date().addingTimeInterval(-60 * 60 * 24)), "a day old is not fresh")
check(StrategyRules.hoursRemaining(stock: 1200, income: 100) == 12, "hours remaining")
check(StrategyRules.hoursRemaining(stock: 1200, income: 0) == nil, "hours remaining with no income")
check(StrategyRules.terrainLabel(0.5) == "+50%", "terrain label +50%")
check(StrategyRules.terrainLabel(-0.5) == "-50%", "terrain label -50%")
check(StrategyRules.terrainLabel(nil) == "no bonus", "terrain label nil")

// MARK: Persistence

section("Persistence")

do {
    var campaign = Campaign(name: "Round Trip")
    campaign.nation.dayOfGame = 7
    campaign.objectives = ["Hold the line", "Take the port"]
    campaign.provinces = [
        ProvinceRecord(name: "Normandy", isCapital: false, isUrban: true, morale: 75,
                       produces: .food, terrain: .plains,
                       buildings: [BuildingRecord(name: "Industry", level: 2, maxLevel: 5)],
                       isOwned: true, provenance: .observed, observedAt: Date()),
    ]
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(campaign)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(Campaign.self, from: data)
    check(decoded.name == campaign.name, "campaign name round trip")
    check(decoded.nation.dayOfGame == 7, "day of game round trip")
    check(decoded.objectives.count == 2, "objectives round trip")
    check(decoded.provinces.count == 1, "provinces round trip")
    check(decoded.provinces.first?.buildings.first?.level == 2, "buildings round trip")
} catch {
    check(false, "campaign round trip threw: \(error)")
}

do {
    var order = Order(title: "Garrison Bavaria", department: .army, objective: "Move a garrison",
                      dedupeKey: "army.garrison.bavaria",
                      guidedSteps: [GuidedStep(instruction: "Select the army", location: "Map", expectedResult: "Army opens")])
    order.status = .approved
    order.commanderNote = "Do it tonight"
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(order)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(Order.self, from: data)
    check(decoded.status == .approved, "order status round trip")
    check(decoded.commanderNote == "Do it tonight", "order note round trip")
    check(decoded.guidedSteps.count == 1, "order steps round trip")
    check(decoded.dedupeKey == "army.garrison.bavaria", "order key round trip")
} catch {
    check(false, "order round trip threw: \(error)")
}

do {
    var settings = AppSettings.default
    settings.emergencyStopEngaged = true
    settings.simulationIterations = 500
    let data = try JSONEncoder().encode(settings)
    let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
    check(decoded.emergencyStopEngaged, "settings round trip")
    check(decoded.simulationIterations == 500, "settings iterations round trip")
} catch {
    check(false, "settings round trip threw: \(error)")
}

do {
    var province = ProvinceRecord(name: "Test", isCapital: false, isUrban: true, morale: 80,
                                  produces: nil, terrain: .plains, buildings: [], isOwned: true,
                                  provenance: .observed, observedAt: Date())
    check(province.fortificationLevel == 0, "no fortification")
    check(province.fortificationReduction == 0, "no fortification reduction")
    province.buildings = [BuildingRecord(name: "Fortification", level: 3, maxLevel: 5)]
    check(province.fortificationLevel == 3, "fortification level")
    check(abs(province.fortificationReduction - 0.3) < 0.001, "fortification reduction")
    province.buildings = [BuildingRecord(name: "Bunker", level: 20, maxLevel: 20)]
    check(province.fortificationReduction <= 0.5, "fortification reduction is capped")
    check(!province.isMoraleCritical, "80% is not critical")
    province.morale = 30
    check(province.isMoraleCritical, "30% is critical")
}

do {
    var campaign = Campaign(name: "Derived")
    campaign.provinces = [
        ProvinceRecord(name: "A", isCapital: false, isUrban: false, morale: 80,
                       produces: nil, terrain: .plains, buildings: [], isOwned: true,
                       provenance: .observed, observedAt: Date()),
        ProvinceRecord(name: "B", isCapital: false, isUrban: false, morale: 40,
                       produces: nil, terrain: .plains, buildings: [], isOwned: true,
                       provenance: .observed, observedAt: Date()),
    ]
    check(campaign.averageMorale == 60, "average morale")
    check(campaign.criticalProvinces.isEmpty, "40% is not below the critical threshold")
    campaign.provinces[1].morale = 30
    check(campaign.criticalProvinces.count == 1, "30% is critical")
}

do {
    let campaign = Campaign(name: "Empty")
    check(campaign.averageMorale == nil, "empty campaign has no average")
    check(campaign.friendlyUnitCount == 0, "empty campaign has no units")
    check(campaign.enemyArmies.isEmpty, "empty campaign has no enemies")
    check(campaign.friendlyComposition.isEmpty, "empty campaign has no composition")
}

check(InterchangeDocument.currentSchemaVersion >= 1, "schema version")
check(StoreError.unsupportedSchema(99).errorDescription?.contains("newer version") == true, "unsupported schema explains itself")

// MARK: Live capture

section("Live capture")

do {
    let line = LiveCaptureLine(t: "Food", x: 0.1, y: 0.8, w: 0.2, h: 0.05, c: 0.9)
    let data = LiveCaptureCoding.line(LiveCaptureRecord(
        kind: .frame, at: 1_700_000_000, lines: [line, LiveCaptureLine(t: "Goods", x: 0.1, y: 0.7, w: 0.2, h: 0.05, c: 0.85)]
    ))
    let decoded = data.flatMap { LiveCaptureCoding.record($0) }
    check(decoded?.kind == .frame, "live record round trip kind")
    check(decoded?.lines?.count == 2, "live record round trip line count")
    check(decoded?.lines?.first?.t == "Food" && decoded?.lines?.first?.c == 0.9, "live record round trip line")
}

do {
    let ended = LiveCaptureRecord(kind: .ended, at: 1_700_000_000, reason: "Stopped from Control Centre.")
    let decoded = LiveCaptureCoding.line(ended).flatMap { LiveCaptureCoding.record($0) }
    check(decoded?.reason == "Stopped from Control Centre.", "live ended reason round trip")
    check(decoded?.lines == nil, "live ended has no lines")
}

do {
    let line = LiveCaptureLine(t: "Food", x: 0.1, y: 0.8, w: 0.2, h: 0.05, c: 0.9)
    let record = LiveCaptureRecord(kind: .frame, at: 0, lines: [line])
    let text = record.recognisedText
    check(text.count == 1, "live recognised text count")
    check(text.first?.text == "Food", "live recognised text content")
    check(text.first?.boundingBox.origin.y == 0.8, "live recognised text bounding box")
    check(text.first?.confidence == 0.9, "live recognised text confidence")
}

do {
    let container = FileManager.default.temporaryDirectory
        .appendingPathComponent("warcabinet-verify-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: container) }

    let capture = ReplayKitCapture(container: container)
    capture.arm(timeout: 60)

    if let armURL = LiveCaptureWire.armURL(in: container),
       let armData = try? Data(contentsOf: armURL),
       let arm = try? JSONDecoder().decode(LiveCaptureArm.self, from: armData) {
        check(arm.timeoutSeconds == 60, "live arming timeout written for the extension")
    } else {
        check(false, "live arming timeout was not written")
    }

    if let url = LiveCaptureWire.recordsURL(in: container) {
        FileManager.default.createFile(atPath: url.path, contents: nil)

        var received: [[RecognisedText]] = []
        capture.onFrame = { received.append($0.text) }

        var data = LiveCaptureCoding.line(LiveCaptureRecord(
            kind: .started, at: Date().timeIntervalSince1970, timeout: 60
        )) ?? Data()
        data.append(LiveCaptureCoding.line(LiveCaptureRecord(
            kind: .frame, at: Date().timeIntervalSince1970,
            lines: [LiveCaptureLine(t: "Food", x: 0, y: 0.9, w: 0.1, h: 0.05, c: 0.9)]
        )) ?? Data())
        try? data.write(to: url)

        let records = capture.readNewRecords()
        check(records.count == 2, "live host read records")
        check(capture.isCapturing, "live capture is reported as recording")
        check(received.count == 1 && received.first?.first?.text == "Food", "live frame delivered to the session")
        check(capture.readNewRecords().isEmpty, "live records are read once")

        capture.stop()
        if let stopURL = LiveCaptureWire.stopRequestURL(in: container) {
            check(FileManager.default.fileExists(atPath: stopURL.path), "live stop request written")
        } else {
            check(false, "live stop request path missing")
        }

        var endedReason: String?
        capture.onEnded = { endedReason = $0 }
        if let endedData = LiveCaptureCoding.line(LiveCaptureRecord(
            kind: .ended, at: Date().timeIntervalSince1970, reason: "Live capture timed out after 60 seconds."
        )), let handle = try? FileHandle(forWritingTo: url) {
            try? handle.seekToEnd()
            try? handle.write(contentsOf: endedData)
            try? handle.close()
        }
        _ = capture.readNewRecords()
        check(!capture.isCapturing, "live ended record ends the capture")
        check(endedReason == "Live capture timed out after 60 seconds.", "live ended reason delivered")
    }
}

// MARK: Ranking from decisions

section("Ranking from decisions")

func decidedOrder(_ key: String, _ department: Department, _ status: OrderStatus) -> Order {
    var order = Order(title: "T-\(key)", department: department, objective: "Objective \(key)", dedupeKey: key)
    order.status = status
    return order
}

func completedOrder(_ key: String, _ department: Department, _ outcome: OrderOutcome?) -> Order {
    var order = decidedOrder(key, department, .completed)
    order.outcome = outcome
    return order
}

func proposalBriefing(_ proposals: [(key: String, department: Department, confidence: Double)]) -> Briefing {
    Briefing(
        campaignID: UUID(), generatedAt: Date(),
        findings: proposals.map { proposal in
            Finding(
                department: proposal.department, title: "T-\(proposal.key)", detail: "Reasoning",
                severity: .caution, confidence: proposal.confidence, evidence: [],
                proposal: Finding.OrderProposal(objective: "Objective \(proposal.key)", dedupeKey: proposal.key)
            )
        },
        conflicts: [], priorities: [], nationalStatus: .caution,
        evidenceQuality: Briefing.EvidenceQuality(observed: 0, estimated: 0, unreadable: 0)
    )
}

do {
    let history = DecisionHistory(orders: [
        decidedOrder("a", .army, .approved), decidedOrder("a", .army, .approved),
        decidedOrder("b", .army, .rejected), decidedOrder("c", .air, .failed),
        decidedOrder("d", .naval, .pending), decidedOrder("e", .naval, .completed),
        decidedOrder("f", .naval, .expired),
    ])
    check(history.tally(forAction: "a") == DecisionHistory.Tally(approved: 2), "history counts approvals by action")
    check(history.tally(forAction: "b") == DecisionHistory.Tally(rejected: 1), "history counts rejections by action")
    check(history.tally(forAction: "d") == DecisionHistory.Tally(), "pending is not a decision")
    check(history.tally(forAction: "e") == DecisionHistory.Tally(approved: 1), "completed counts as an approval")
    check(history.tally(for: .army) == DecisionHistory.Tally(approved: 2, rejected: 1), "history counts by department")
    check(history.tally(for: .naval) == DecisionHistory.Tally(approved: 1), "department with a completed order")
}

do {
    let drafted = Cabinet.draftOrders(
        from: proposalBriefing([("rejected", .army, 0.6), ("approved", .army, 0.6)]),
        existing: [
            decidedOrder("rejected", .army, .rejected), decidedOrder("rejected", .army, .rejected),
            decidedOrder("approved", .army, .completed), decidedOrder("approved", .army, .completed),
        ],
        settings: .default
    )
    check(drafted.count == 2, "ranking drafts both proposals")
    check(drafted.first?.dedupeKey == "approved", "an approved action ranks above a rejected one")
    check((drafted.first?.confidence ?? 0) > 0.6, "approved advice is lifted")
    check((drafted.last?.confidence ?? 1) < 0.6, "rejected advice is lowered")
}

do {
    let drafted = Cabinet.draftOrders(
        from: proposalBriefing([("tripped", .army, 0.5), ("fresh", .army, 0.5)]),
        existing: [decidedOrder("tripped", .army, .failed)],
        settings: .default
    )
    check(drafted.first?.dedupeKey == "fresh", "failed advice ranks below fresh advice")
    check((drafted.last?.confidence ?? 1) < 0.5, "failed advice is lowered")
}

do {
    let drafted = Cabinet.draftOrders(
        from: proposalBriefing([("a", .army, 0.5), ("b", .air, 0.5)]),
        existing: [decidedOrder("x", .army, .approved), decidedOrder("y", .air, .failed)],
        settings: .default
    )
    let army = drafted.first { $0.department == .army }
    let air = drafted.first { $0.department == .air }
    check((army?.confidence ?? 0) > 0.5, "accurate department is lifted")
    check((air?.confidence ?? 0) < 0.5, "department that was wrong is lowered")
    check((army?.confidence ?? 0) > (air?.confidence ?? 1), "accurate department outweighs the other")
}

do {
    var approvedWithOutcome = decidedOrder("a", .army, .approved)
    approvedWithOutcome.outcome = .achieved
    let history = DecisionHistory(orders: [
        completedOrder("c", .army, .achieved),
        completedOrder("d", .army, .notAchieved),
        completedOrder("e", .air, .unknown),
        completedOrder("f", .air, nil),
        approvedWithOutcome,
    ])
    check(history.outcomeTally(for: .army) == DecisionHistory.OutcomeTally(achieved: 1, missed: 1),
          "history counts recorded outcomes on completed orders only")
    check(history.outcomeTally(for: .air) == DecisionHistory.OutcomeTally(),
          "unknown and unrecorded outcomes count neither way")
    check(history.outcomeTally(for: .naval) == DecisionHistory.OutcomeTally(),
          "a department with no completed outcomes counts neither way")
}

do {
    let drafted = Cabinet.draftOrders(
        from: proposalBriefing([("a", .army, 0.5), ("b", .air, 0.5), ("c", .naval, 0.5)]),
        existing: [
            completedOrder("done", .army, .achieved),
            completedOrder("missed", .air, .notAchieved),
            completedOrder("plain", .naval, nil),
        ],
        settings: .default
    )
    let army = drafted.first { $0.department == .army }
    let air = drafted.first { $0.department == .air }
    let naval = drafted.first { $0.department == .naval }
    check((army?.confidence ?? 0) > (naval?.confidence ?? 1), "achieved advice outweighs unjudged advice")
    check((naval?.confidence ?? 0) > (air?.confidence ?? 1), "missed advice weighs below unjudged advice")
}

do {
    let evidenceID = UUID()
    let finding = Finding(
        department: .army, title: "T-k", detail: "Reasoning", severity: .caution, confidence: 0.5,
        evidence: [evidenceID],
        proposal: Finding.OrderProposal(
            objective: "Objective k", dedupeKey: "k", affectedTargets: ["Bavaria"],
            estimatedMinutes: 30, expectedBenefit: "Benefit", risk: "Risk"
        )
    )
    let briefing = Briefing(
        campaignID: UUID(), generatedAt: Date(), findings: [finding], conflicts: [], priorities: [],
        nationalStatus: .caution,
        evidenceQuality: Briefing.EvidenceQuality(observed: 1, estimated: 0, unreadable: 0)
    )
    let drafted = Cabinet.draftOrders(from: briefing, existing: [decidedOrder("x", .army, .approved)], settings: .default)
    let order = drafted.first
    check(order?.dedupeKey == "k" && order?.objective == "Objective k" && order?.title == "T-k", "ranking leaves the proposal's words alone")
    check(order?.reasoning == "Reasoning", "ranking leaves the reasoning alone")
    check(order?.evidence == [evidenceID], "ranking leaves the evidence alone")
    check(order?.affectedTargets == ["Bavaria"] && order?.estimatedMinutes == 30, "ranking leaves the proposal's targets alone")
    check(order?.confidence == 0.6, "ranking changes only the confidence")
}

do {
    let history = DecisionHistory(orders: [
        decidedOrder("a", .army, .approved), decidedOrder("a", .army, .approved),
        decidedOrder("a", .army, .approved), decidedOrder("a", .army, .approved),
    ])
    check(DecisionRanking.confidence(1.0, forAction: "a", department: .army, history: history) == 1.0, "confidence is clamped at one")
    check(DecisionRanking.confidence(0.0, forAction: "z", department: .naval, history: history) == 0.0, "confidence is clamped at zero")
}

do {
    let drafted = Cabinet.draftOrders(
        from: proposalBriefing([("b", .army, 0.5), ("a", .army, 0.5)]),
        existing: [], settings: .default
    )
    check(drafted.map(\.dedupeKey) == ["b", "a"], "ties keep the cabinet's own order")
}

// MARK: Share extension hand-in

section("Share extension hand-in")

do {
    let container = FileManager.default.temporaryDirectory
        .appendingPathComponent("warcabinet-verify-share-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: container) }

    let inbox = ShareInbox(container: container)
    let roundID = UUID()
    inbox.publish(round: roundID, name: "Europe 22", doctrine: .axis)

    if let url = ShareWire.activeURL(in: container),
       let data = try? Data(contentsOf: url),
       let round = try? JSONDecoder().decode(SharedRound.self, from: data) {
        check(round.id == roundID && round.name == "Europe 22", "the open round is published for the extension")
        check(round.doctrine == Doctrine.axis.rawValue && round.asDoctrine == .axis, "the doctrine is published for the extension")
    } else {
        check(false, "the open round was not published")
    }

    // What the extension writes on Import: one folder, the images and their record.
    let shareID = UUID()
    let campaignID = UUID()
    if let pending = ShareWire.pendingURL(in: container) {
        let folder = pending.appendingPathComponent(shareID.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("first".utf8).write(to: folder.appendingPathComponent("image-1"))
        let capture = SharedCapture(
            id: shareID, campaignID: campaignID, campaignName: "Europe 22",
            doctrine: Doctrine.axis.rawValue, addedAt: 1_700_000_000, images: ["image-1"]
        )
        if let encoded = try? JSONEncoder().encode(capture) {
            try? encoded.write(to: folder.appendingPathComponent("share.json"))
        }

        let pendingCaptures = inbox.pending()
        check(pendingCaptures.count == 1, "the app reads the shared capture")
        check(pendingCaptures.first?.campaignID == campaignID, "the capture names its round")
        check(pendingCaptures.first?.campaignName == "Europe 22", "the capture names the round's title")
        check(inbox.imageData(named: "image-1", in: capture) == Data("first".utf8), "the shared image is handed over as it was")
        check(inbox.imageData(named: "missing", in: capture) == nil, "a missing image is not invented")

        inbox.remove(shareID)
        check(inbox.pending().isEmpty, "a capture is cleared from the inbox once applied")
        check(inbox.imageData(named: "image-1", in: capture) == nil, "a removed capture leaves no image behind")
    }

    inbox.clearActive()
    if let url = ShareWire.activeURL(in: container) {
        check(!FileManager.default.fileExists(atPath: url.path), "closing the round clears the hint")
    }
}

// MARK: Campaign digest

section("Campaign digest")

func digestOrder(_ key: String, _ department: Department, _ status: OrderStatus) -> Order {
    var order = Order(title: "T-\(key)", department: department, objective: "Objective \(key)", dedupeKey: key)
    order.status = status
    return order
}

do {
    let digest = CampaignDigest.build(
        campaign: Campaign(name: "Digest Round"),
        orders: [
            digestOrder("a1", .army, .approved), digestOrder("a2", .army, .approved),
            digestOrder("a3", .army, .rejected), digestOrder("b1", .air, .approved),
            digestOrder("b2", .air, .rejected), digestOrder("c1", .naval, .failed),
            digestOrder("p1", .production, .pending), digestOrder("e1", .research, .expired),
        ],
        briefing: nil
    )
    check(digest.approved == 3 && digest.rejected == 2 && digest.failed == 1, "digest counts decisions taken")
    check(digest.departments.map(\.department) == [.army, .air, .naval], "digest ranks departments by accuracy")
    check(digest.departments.first?.approved == 2 && digest.departments.first?.total == 3, "digest keeps the decisions behind the figure")
    check(abs((digest.departments.first?.accuracy ?? 0) - 2.0 / 3.0) < 1e-9, "digest accuracy is approved over decided")
    check(digest.departments.first?.status == .caution && digest.departments.last?.status == .critical, "digest reads accuracy as a status")
    check(digest.openOrders.map(\.dedupeKey) == ["a1", "a2", "b1", "p1"], "digest lists open orders only")
    check(digest.briefing == nil && digest.lastBriefing == nil && digest.lastCollection == nil, "digest without a briefing or collection says so")
}

do {
    var campaign = Campaign(name: "Digest Round")
    campaign.provinces = [
        ProvinceRecord(name: "Hold", isCapital: false, isUrban: false, morale: 85, produces: nil, terrain: .plains, buildings: [], isOwned: true, provenance: .observed, observedAt: Date()),
        ProvinceRecord(name: "Watch", isCapital: false, isUrban: false, morale: 55, produces: nil, terrain: .plains, buildings: [], isOwned: true, provenance: .observed, observedAt: Date()),
        ProvinceRecord(name: "Crisis", isCapital: true, isUrban: true, morale: 30, produces: nil, terrain: .plains, buildings: [], isOwned: true, provenance: .observed, observedAt: Date()),
        ProvinceRecord(name: "Enemy", isCapital: false, isUrban: false, morale: 10, produces: nil, terrain: .plains, buildings: [], isOwned: false, provenance: .observed, observedAt: Date()),
    ]
    let collectionAt = Date().addingTimeInterval(-3600)
    campaign.lastCollection = CollectionRecord(
        startedAt: collectionAt.addingTimeInterval(-60), endedAt: collectionAt,
        framesRead: 3, framesUnreadable: 0, recordsCreated: 2, recordsUpdated: 0
    )
    let briefing = Briefing(
        campaignID: campaign.id, generatedAt: Date().addingTimeInterval(-600),
        findings: [], conflicts: [], priorities: ["Army: Hold the line"], nationalStatus: .sound,
        evidenceQuality: Briefing.EvidenceQuality(observed: 2, estimated: 0, unreadable: 0)
    )
    let digest = CampaignDigest.build(campaign: campaign, orders: [], briefing: briefing)
    check(digest.provincesNeedingAttention.map(\.name) == ["Crisis", "Watch"], "digest names owned provinces below the watch line, worst first")
    check(digest.briefing?.generatedAt == briefing.generatedAt && digest.lastBriefing == briefing.generatedAt, "digest carries the latest briefing and when it was made")
    check(digest.lastCollection == collectionAt, "digest carries when the last collection was made")
}

// MARK: Province dossier

section("Province dossier")

do {
    let target = ProvinceRecord(
        name: "Bavaria", isCapital: false, isUrban: true, morale: 62,
        produces: .metal, terrain: .plains,
        buildings: [
            BuildingRecord(name: "Industry", level: 2, maxLevel: 5),
            BuildingRecord(name: "Fortification", level: 3, maxLevel: 5),
        ],
        isOwned: true, provenance: .observed, observedAt: Date()
    )
    var pending = Order(title: "Garrison Bavaria", department: .army, objective: "Move a garrison", dedupeKey: "garrison", affectedTargets: ["Bavaria"])
    pending.status = .pending
    var completed = Order(title: "Garrison Bavaria again", department: .army, objective: "Move a garrison", dedupeKey: "garrison2", affectedTargets: ["Bavaria"])
    completed.status = .completed
    var titled = Order(title: "Reinforce the Bavaria line", department: .army, objective: "Hold", dedupeKey: "reinforce")
    titled.status = .inProgress
    var unrelated = Order(title: "Hold Saxony", department: .army, objective: "Hold", dedupeKey: "hold", affectedTargets: ["Saxony"])
    unrelated.status = .pending

    let cited = Finding(
        department: .industry, title: "Industry at level 2", detail: "A building in a province.",
        severity: .caution, confidence: 0.7, evidence: [target.id]
    )
    let named = Finding(
        department: .army, title: "Capital Bavaria appears ungarrisoned", detail: "No friendly army was recorded.",
        severity: .caution, confidence: 0.55, evidence: []
    )
    let other = Finding(
        department: .research, title: "Infantry is still at level 2", detail: "Research is available.",
        severity: .caution, confidence: 0.7, evidence: []
    )
    let briefing = Briefing(
        campaignID: UUID(), generatedAt: Date(), findings: [cited, named, other],
        conflicts: [], priorities: [], nationalStatus: .caution,
        evidenceQuality: Briefing.EvidenceQuality(observed: 1, estimated: 0, unreadable: 0)
    )

    let dossier = ProvinceDossier.build(
        province: target,
        orders: [pending, completed, titled, unrelated],
        briefing: briefing
    )
    check(dossier.province.name == "Bavaria" && dossier.province.morale == 62, "dossier carries the observed facts")
    check(dossier.province.terrain == .plains && dossier.province.produces == .metal, "dossier carries terrain and production")
    check(dossier.province.provenance == .observed, "dossier keeps provenance")
    check(dossier.buildings.map(\.name) == ["Industry", "Fortification"] && dossier.buildings.map(\.level) == [2, 3], "dossier lists the buildings known with their levels")
    check(dossier.openOrders.map(\.title) == ["Garrison Bavaria", "Reinforce the Bavaria line"], "dossier names only open orders that name the province")
    check(dossier.findings.count == 2 && dossier.findings.contains { $0.title.contains("Industry at level 2") } && dossier.findings.contains { $0.title.contains("ungarrisoned") }, "dossier names findings by evidence or name")
    check(dossier.briefingAt == briefing.generatedAt, "dossier carries when the briefing was made")

    let bare = ProvinceRecord(
        name: "Saxony", isCapital: false, isUrban: false, morale: 80,
        produces: nil, terrain: .plains, buildings: [], isOwned: true,
        provenance: .observed, observedAt: Date()
    )
    let empty = ProvinceDossier.build(province: bare, orders: [], briefing: nil)
    check(empty.briefingAt == nil && empty.findings.isEmpty && empty.buildings.isEmpty && empty.openOrders.isEmpty, "dossier without a briefing or findings is honest")
}

// MARK: Summary

print("")
print(checks - failures == checks
      ? "PASS \(checks) checks"
      : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
