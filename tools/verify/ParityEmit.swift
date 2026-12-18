// Emits the cross-platform parity corpus from the Swift engine.
//
// The C# engine (tools/ParityTool) must reproduce every value in this file. The
// corpus is generated here rather than in C# because the Swift implementation is
// the original: the rules were written against the wiki first, and the Windows
// port has to match it, not the other way round.
//
// Usage: ParityEmit <catalogue.txt> <out.json>

import Foundation
import CoreGraphics

// MARK: - Wire types

/// One named set of values. A flat map of dotted keys keeps the schema in one
/// place instead of two languages' worth of types that would drift apart.
struct ParityCase: Codable {
    var id: String
    var kind: String
    var values: [String: Double]
}

struct ParityCorpus: Codable {
    var schemaVersion: Int
    var generatedBy: String
    var generatedAt: String
    var cases: [ParityCase]
}

// MARK: - Helpers

func jsonNumber(_ value: Double) -> Double {
    // JSON cannot carry NaN or infinity. Nothing in the corpus should produce
    // them; if something does, writing a sentinel is better than a crash
    // because the comparison will then fail loudly on the other platform.
    guard value.isFinite else { return Double.nan }
    return value
}

/// Builds the identifier for a catalogue case. Must match ParityCases.cs.
func catalogueId(_ unit: String, _ level: Int, _ doctrine: Doctrine) -> String {
    "catalogue|\(unit)|\(level)|\(doctrine.rawValue)"
}

/// The reference armies. Must match ReferenceArmies in ParityCases.cs exactly,
/// including order, so the case ids line up.
func referenceArmies() -> [(id: String, army: Army)] {
    func make(_ name: String,
              _ units: [(String, Int)],
              doctrine: Doctrine = .allies,
              terrain: Terrain = .plains,
              core: Bool = false,
              fortification: Double = 0) -> Army {
        Army(
            name: name,
            doctrine: doctrine,
            units: units.map { ArmyUnit(unit: $0.0, level: 3, count: $0.1) },
            terrain: terrain,
            inCoreProvince: core,
            fortificationReduction: fortification
        )
    }

    return [
        ("ten-infantry", make("A", [("Infantry", 10)])),
        ("thirty-infantry", make("A", [("Infantry", 30)])),
        ("mixed-armour", make("A", [("Infantry", 10), ("Light Tank", 10), ("Anti Tank", 10)])),
        ("armour-heavy", make("A", [("Heavy Tank", 8), ("Medium Tank", 6)])),
        ("air", make("A", [("Interceptor", 6), ("Tactical Bomber", 4)])),
        ("naval", make("A", [("Battleship", 3), ("Destroyer", 5), ("Submarine", 4)])),
        ("forest", make("A", [("Infantry", 12)], terrain: .forest)),
        ("urban", make("A", [("Infantry", 12)], terrain: .urban)),
        ("mountains", make("A", [("Artillery", 8)], terrain: .mountains)),
        ("core", make("A", [("Infantry", 10)], core: true)),
        ("fortified", make("A", [("Infantry", 10)], fortification: 0.4)),
        ("axis-mixed", make("A", [("Infantry", 10), ("Heavy Tank", 6)], doctrine: .axis)),
        ("comintern-mixed", make("A", [("Infantry", 10), ("Medium Tank", 6)], doctrine: .comintern)),
        ("panasian-mixed", make("A", [("Infantry", 10), ("Light Tank", 8)], doctrine: .panAsian)),
    ]
}

/// The reference battles. Must match ReferenceBattles in ParityCases.cs.
func referenceBattles() -> [(id: String, attacker: Army, defender: Army, stance: CombatStance)] {
    let armies = Dictionary(uniqueKeysWithValues: referenceArmies().map { ($0.id, $0.army) })
    return [
        ("even-infantry", armies["ten-infantry"]!, armies["ten-infantry"]!, .mutual),
        ("infantry-vs-militia", armies["ten-infantry"]!, armies["thirty-infantry"]!, .mutual),
        ("tanks-vs-infantry", armies["armour-heavy"]!, armies["ten-infantry"]!, .attackerOnly),
        ("fortified-defence", armies["armour-heavy"]!, armies["fortified"]!, .attackerOnly),
        ("air-strike", armies["air"]!, armies["ten-infantry"]!, .airAttack),
        ("air-patrol", armies["air"]!, armies["ten-infantry"]!, .airPatrol),
        ("naval", armies["naval"]!, armies["naval"]!, .mutual),
        ("terrain-forest", armies["ten-infantry"]!, armies["forest"]!, .mutual),
        ("core-defence", armies["armour-heavy"]!, armies["core"]!, .mutual),
        ("cross-doctrine", armies["axis-mixed"]!, armies["comintern-mixed"]!, .mutual),
    ]
}

// MARK: - Entry point

@main
struct ParityEmit {
    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else {
            FileHandle.standardError.write(Data("usage: ParityEmit <catalogue> <out.json>\n".utf8))
            exit(2)
        }

        let cataloguePath = arguments[1]
        let outputPath = arguments[2]

        let catalogue = UnitCatalogue.shared
        do {
            try catalogue.ingest(try String(contentsOfFile: cataloguePath, encoding: .utf8))
        } catch {
            FileHandle.standardError.write(Data("catalogue load failed: \(error)\n".utf8))
            exit(1)
        }

        var cases: [ParityCase] = []

        cases += catalogueCases(catalogue)
        cases += potentialCases()
        cases += battleCases()
        cases += randomCases()
        cases += simulationCases()
        cases += cabinetCases()

        let corpus = ParityCorpus(
            schemaVersion: 1,
            generatedBy: "War Cabinet Mobile (Swift)",
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            cases: cases
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(corpus)
        try data.write(to: URL(fileURLWithPath: outputPath))

        print("Wrote \(cases.count) cases to \(outputPath)")
    }

    // MARK: 1. Every resolvable unit/level/doctrine
    static func catalogueCases(_ catalogue: UnitCatalogue) -> [ParityCase] {
        var cases: [ParityCase] = []
        for unit in catalogue.unitNames {
            for level in catalogue.describedLevels(of: unit) {
                for doctrine in Doctrine.allCases {
                    guard let record = catalogue.resolve(unit: unit, level: level, doctrine: doctrine).record else { continue }

                    var values: [String: Double] = [
                        "hitpoints": jsonNumber(record.hitpoints),
                        "averageDamage": jsonNumber(record.averageDamage),
                        "buildSeconds": jsonNumber(record.production.minTimeInSeconds),
                    ]

                    for armor in ArmorClass.allCases {
                        let profile = record.combat[armor]
                        values["attack.\(armor.rawValue)"] = jsonNumber(profile.attack)
                        values["defense.\(armor.rawValue)"] = jsonNumber(profile.defense ?? 0)
                        values["defenseIsNull.\(armor.rawValue)"] = profile.defense == nil ? 1 : 0
                    }

                    for (resource, cost) in record.production.costs {
                        values["cost.\(resource.rawValue)"] = jsonNumber(cost)
                    }

                    for terrain in Terrain.allCases {
                        let effect = record.terrainEffect(terrain)
                        values["terrain.\(terrain.rawValue).strength"] = jsonNumber(effect.strengthModifier ?? 0)
                        values["terrain.\(terrain.rawValue).speed"] = jsonNumber(effect.speedModifier ?? 0)
                        values["terrain.\(terrain.rawValue).health"] = jsonNumber(effect.health ?? 0)
                    }

                    cases.append(ParityCase(
                        id: catalogueId(unit, level, doctrine),
                        kind: "catalogue",
                        values: values
                    ))
                }
            }
        }
        return cases
    }

    // MARK: 2. Damage potential
    static func potentialCases() -> [ParityCase] {
        var cases: [ParityCase] = []
        for (id, army) in referenceArmies() {
            let potential = DamageCalculator.potential(for: army)
            var values: [String: Double] = [:]
            for armor in ArmorClass.allCases {
                values["attack.\(armor.rawValue)"] = jsonNumber(potential.attack(against: armor))
                values["defense.\(armor.rawValue)"] = jsonNumber(potential.defense(against: armor))
                values["attackEff.\(armor.rawValue)"] = jsonNumber(potential.attackEfficiency[armor] ?? 0)
                values["defenseEff.\(armor.rawValue)"] = jsonNumber(potential.defenseEfficiency[armor] ?? 0)
            }
            cases.append(ParityCase(id: "potential|\(id)", kind: "potential", values: values))
        }
        return cases
    }

    // MARK: 3. Whole battles
    static func battleCases() -> [ParityCase] {
        var cases: [ParityCase] = []
        let seeds: [UInt64] = [1, 7, 42, 12345, 0x5EED]
        for (id, attacker, defender, stance) in referenceBattles() {
            for seed in seeds {
                let result = CombatEngine.resolve(attacker: attacker, defender: defender, stance: stance, seed: seed)

                var values: [String: Double] = [
                    "exchanges": Double(result.exchangeCount),
                    "durationMinutes": jsonNumber(result.durationMinutes),
                    "attackerWon": result.attackerWon ? 1 : 0,
                ]
                for index in result.attackerAfter.counts.indices {
                    values["attackerCount.\(index)"] = Double(result.attackerAfter.counts[index])
                    values["attackerHp.\(index)"] = jsonNumber(result.attackerAfter.hitpoints[index])
                }
                for index in result.defenderAfter.counts.indices {
                    values["defenderCount.\(index)"] = Double(result.defenderAfter.counts[index])
                    values["defenderHp.\(index)"] = jsonNumber(result.defenderAfter.hitpoints[index])
                }
                for (index, round) in result.rounds.enumerated() {
                    values["round.\(index).attack"] = jsonNumber(round.attackDamage)
                    values["round.\(index).defense"] = jsonNumber(round.defenseDamage)
                    values["round.\(index).roll"] = jsonNumber(round.randomFactor)
                }
                cases.append(ParityCase(id: "battle|\(id)|seed\(seed)", kind: "battle", values: values))
            }
        }
        return cases
    }

    // MARK: 4. Seeded random sequence
    static func randomCases() -> [ParityCase] {
        var random = SeededRandom(seed: 0x1234_5678)
        var values: [String: Double] = [:]
        for index in 0..<64 {
            values["value.\(index)"] = Double(random.next())
        }
        return [ParityCase(id: "random|sequence", kind: "random", values: values)]
    }

    // MARK: 5. Simulation aggregates
    static func simulationCases() -> [ParityCase] {
        var cases: [ParityCase] = []
        for (id, attacker, defender, stance) in referenceBattles().prefix(4) {
            let result = CombatSimulator.run(
                attacker: attacker,
                defender: defender,
                stance: stance,
                iterations: 200,
                seed: 0x5EED
            )
            cases.append(ParityCase(
                id: "simulation|\(id)",
                kind: "simulation",
                values: [
                    "iterations": Double(result.iterations),
                    "attackerWins": Double(result.attackerWins),
                    "defenderWins": Double(result.defenderWins),
                    "draws": Double(result.mutualDestruction),
                    "expectedAttackerSurvivors": jsonNumber(result.expectedAttackerSurvivors),
                    "expectedDefenderSurvivors": jsonNumber(result.expectedDefenderSurvivors),
                    "lossLow": jsonNumber(result.attackerLossLow),
                    "lossHigh": jsonNumber(result.attackerLossHigh),
                ]
            ))
        }
        return cases
    }

    // MARK: 6. The cabinet itself
    //
    // Recommendations are the product, so agreeing only on arithmetic would be a
    // hollow guarantee. These cases require both platforms to reach the same
    // findings, severities, confidences, priorities and drafted orders from the
    // same campaign. Must match ReferenceCampaigns in ParityCases.cs.
    static func cabinetCases() -> [ParityCase] {
        referenceCampaigns().map(cabinetCase)
    }

    static func cabinetCase(_ campaign: Campaign) -> ParityCase {
        let reference = ISO8601DateFormatter().date(from: "2026-01-15T12:00:00Z") ?? Date()
        let briefing = Cabinet.convene(on: campaign, now: reference)
        let drafted = Cabinet.draftOrders(
            from: briefing,
            existing: [],
            settings: AppSettings.default,
            now: reference
        )

        var values: [String: Double] = [
            "findingCount": Double(briefing.findings.count),
            "conflictCount": Double(briefing.conflicts.count),
            "priorityCount": Double(briefing.priorities.count),
            "nationalStatus": Double(statusIndex(briefing.nationalStatus)),
            "draftCount": Double(drafted.count),
            "observed": Double(briefing.evidenceQuality.observed),
            "estimated": Double(briefing.evidenceQuality.estimated),
            "unreadable": Double(briefing.evidenceQuality.unreadable),
        ]

        for (index, finding) in briefing.findings.enumerated() {
            values["finding.\(index).severity"] = Double(statusIndex(finding.severity))
            values["finding.\(index).confidence"] = jsonNumber(finding.confidence)
            values["finding.\(index).hasProposal"] = finding.proposal == nil ? 0 : 1
            values["finding.\(index).department"] = Double(departmentIndex(finding.department))
        }

        for (index, order) in drafted.enumerated() {
            values["order.\(index).confidence"] = jsonNumber(order.confidence)
            values["order.\(index).minutes"] = Double(order.estimatedMinutes)
            values["order.\(index).steps"] = Double(order.guidedSteps.count)
        }

        return ParityCase(id: "cabinet|\(campaign.name)", kind: "cabinet", values: values)
    }

    /// The integer codes for OperationalStatus. Must match the C# enum order.
    static func statusIndex(_ status: OperationalStatus) -> Int {
        switch status {
        case .sound: return 0
        case .caution: return 1
        case .critical: return 2
        case .unknown: return 3
        }
    }

    /// The integer codes for Department. Must match the C# enum order.
    static func departmentIndex(_ department: Department) -> Int {
        switch department {
        case .chiefOfStaff: return 0
        case .army: return 1
        case .air: return 2
        case .naval: return 3
        case .industry: return 4
        case .production: return 5
        case .research: return 6
        case .intelligence: return 7
        case .diplomacy: return 8
        case .logistics: return 9
        case .strategicPlanning: return 10
        }
    }

    /// The campaign states whose cabinet output both platforms must reproduce.
    static func referenceCampaigns() -> [Campaign] {
        var campaigns: [Campaign] = []

        // A: a small round with a critical-morale province and an ungarrisoned
        //    capital.
        do {
            var campaign = Campaign(name: "Alpha")
            campaign.nation.dayOfGame = 10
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
            campaign.armies = [
                ArmyRecord(
                    name: "1st Army", owner: "Me", doctrine: .allies, isFriendly: true,
                    units: [ArmyUnit(unit: "Infantry", level: 2, count: 10)],
                    terrain: .plains, provinceName: "Saxony", destination: nil, arrivalAt: nil,
                    provenance: .observed, observedAt: Date()
                ),
            ]
            campaigns.append(campaign)
        }

        // B: enemy armour with no anti-armour answer, plus unescorted transports.
        do {
            var campaign = Campaign(name: "Bravo")
            campaign.nation.dayOfGame = 16
            campaign.provinces = [
                ProvinceRecord(
                    name: "Normandy", isCapital: false, isUrban: true, morale: 80,
                    produces: nil, terrain: .plains, buildings: [], isOwned: true,
                    provenance: .observed, observedAt: Date()
                ),
            ]
            campaign.armies = [
                ArmyRecord(
                    name: "Home Guard", owner: "Me", doctrine: .allies, isFriendly: true,
                    units: [ArmyUnit(unit: "Infantry", level: 3, count: 12)],
                    terrain: .plains, provinceName: "Normandy", destination: nil, arrivalAt: nil,
                    provenance: .observed, observedAt: Date()
                ),
                ArmyRecord(
                    name: "Convoy", owner: "Me", doctrine: .allies, isFriendly: true,
                    units: [ArmyUnit(unit: "Transport Ship", level: 1, count: 4)],
                    terrain: .sea, provinceName: nil, destination: nil, arrivalAt: nil,
                    provenance: .observed, observedAt: Date()
                ),
                ArmyRecord(
                    name: "Panzer Group", owner: "Them", doctrine: .axis, isFriendly: false,
                    units: [
                        ArmyUnit(unit: "Heavy Tank", level: 3, count: 12),
                        ArmyUnit(unit: "Medium Tank", level: 3, count: 6),
                    ],
                    terrain: .plains, provinceName: nil, destination: nil, arrivalAt: nil,
                    provenance: .observed, observedAt: Date()
                ),
            ]
            campaigns.append(campaign)
        }

        // C: enemy air with nothing to meet it, and a resource running out.
        do {
            var campaign = Campaign(name: "Charlie")
            campaign.nation.dayOfGame = 24
            campaign.objectives = ["Hold the line"]
            campaign.economy = EconomySnapshot(
                stock: [
                    .food: 400, .goods: 9000, .metal: 9000, .oil: 9000, .rareMaterials: 9000,
                ],
                hourlyIncome: [
                    .food: 100, .goods: 100, .metal: 100, .oil: 100, .rareMaterials: 100,
                ],
                provenance: .observed,
                observedAt: Date()
            )
            campaign.armies = [
                ArmyRecord(
                    name: "Air Raid", owner: "Them", doctrine: .allies, isFriendly: false,
                    units: [ArmyUnit(unit: "Tactical Bomber", level: 3, count: 5)],
                    terrain: .plains, provinceName: nil, destination: nil, arrivalAt: nil,
                    provenance: .observed, observedAt: Date()
                ),
            ]
            campaigns.append(campaign)
        }

        // D: an empty round, where most departments must stay silent.
        campaigns.append(Campaign(name: "Delta"))

        return campaigns
    }
}
