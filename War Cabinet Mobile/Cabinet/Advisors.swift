import Foundation

// MARK: - Findings

/// One thing a general noticed, before it becomes an order.
///
/// A finding is the cabinet's unit of thought. It is advisory: it proposes, it
/// does not act. Findings that survive the cabinet meeting become orders.
struct Finding: Identifiable, Hashable {
    var id = UUID()
    var department: Department
    var title: String
    var detail: String
    var severity: OperationalStatus
    /// 0...1. Held down by the quality of the evidence behind it.
    var confidence: Double
    /// Ids of the campaign records this rests on.
    var evidence: [UUID]
    /// Set when the finding warrants a concrete order.
    var proposal: OrderProposal?

    struct OrderProposal: Hashable {
        var objective: String
        var dedupeKey: String
        var affectedTargets: [String] = []
        var requiredResources: [ResourceType: Double] = [:]
        var estimatedMinutes: Int = 0
        var expectedBenefit: String = ""
        var risk: String = ""
        var steps: [GuidedStep] = []
    }
}

// MARK: - Rule helpers

/// Shared thresholds and arithmetic the departments use.
///
/// Keeping these in one place means every general judges readiness the same
/// way, so a red light in one department is a red light in all of them.
enum StrategyRules {

    /// Morale below this is treated as an uprising risk.
    static let criticalMorale: Double = 40
    /// Morale below this is worth watching.
    static let watchMorale: Double = 60

    /// The scale of army the game's combat formula can use without efficiency
    /// loss. Beyond ten units an army cannot bring all of them to bear.
    static let fullEfficiencyStackSize = 10

    /// Resource stock, in hours of income, below which a shortage is called.
    static let shortageHours: Double = 6

    /// Resource stock, in hours of income, above which a surplus is called.
    static let surplusHours: Double = 24

    /// A figure in the compact form the game's screens use, as "1.2k".
    static func compactFigure(_ value: Double) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fk", value / 1_000) }
        return String(format: "%.0f", value)
    }

    /// How old intelligence may be before it stops counting as current.
    static let intelligenceFreshness: TimeInterval = 60 * 60 * 12

    /// The worst status among a set, for rolling department health up into a
    /// national picture.
    static func worst(_ statuses: [OperationalStatus]) -> OperationalStatus {
        if statuses.contains(.critical) { return .critical }
        if statuses.contains(.caution) { return .caution }
        if statuses.contains(.sound) { return .sound }
        return .unknown
    }

    /// Whether a set of observations is recent enough to reason from.
    static func isFresh(_ date: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(date) < intelligenceFreshness
    }

    /// Hours of production left at the current stock and income.
    static func hoursRemaining(stock: Double?, income: Double?) -> Double? {
        guard let stock, let income, income > 0 else { return nil }
        return stock / income
    }

    /// Descriptive multiplier label for a terrain strength modifier.
    static func terrainLabel(_ modifier: Double?) -> String {
        guard let modifier, modifier != 0 else { return "no bonus" }
        let percent = Int((modifier * 100).rounded())
        return percent > 0 ? "+\(percent)%" : "\(percent)%"
    }
}

// MARK: - Army Command

enum ArmyAdvisor {

    static func findings(for campaign: Campaign, now: Date = Date()) -> [Finding] {
        var findings: [Finding] = []

        let friendly = campaign.friendlyArmies
        let enemy = campaign.enemyArmies

        // 1. Defensive gaps: owned provinces with a guardable centre and no army
        //    near it. Only called when we actually know about both sides.
        if !campaign.ownedProvinces.isEmpty {
            let namedArmyProvinces = Set(friendly.compactMap(\.provinceName).map { $0.lowercased() })
            let capitals = campaign.ownedProvinces.filter(\.isCapital)
            for capital in capitals where !namedArmyProvinces.contains(capital.name.lowercased()) {
                findings.append(Finding(
                    department: .army,
                    title: "Capital \(capital.name) appears ungarrisoned",
                    detail: "No friendly army was recorded in \(capital.name). A province centre held without a garrison is taken the moment an enemy reaches it.",
                    severity: .caution,
                    confidence: 0.55,
                    evidence: [capital.id],
                    proposal: Finding.OrderProposal(
                        objective: "Move a garrison into \(capital.name) and confirm the province centre is held.",
                        dedupeKey: "army.garrison.\(capital.name.lowercased())",
                        affectedTargets: [capital.name],
                        estimatedMinutes: 120,
                        expectedBenefit: "Removes an unguarded capture point in your core territory.",
                        risk: "Ties down a formation that might be needed on the line. Choose the smallest force that will hold.",
                        steps: [
                            GuidedStep(instruction: "Select the nearest friendly army of 3 or more units.",
                                       location: "Map",
                                       expectedResult: "The army interface opens at the bottom of the screen."),
                            GuidedStep(instruction: "Tap Move and target the centre of \(capital.name).",
                                       location: "Army interface",
                                       expectedResult: "A movement order with an arrival time appears on the map."),
                            GuidedStep(instruction: "Confirm the army is marked as stationed in \(capital.name) on arrival.",
                                       location: "Map",
                                       expectedResult: "The province centre shows a friendly army marker."),
                        ]
                    )
                ))
            }
        }

        // 2. Over-large stacks: units past the tenth contribute nothing on
        //    offence, so a stack of 30 is really a stack of 10 plus 20 idle units.
        for army in friendly where army.totalUnits > StrategyRules.fullEfficiencyStackSize * 2 {
            findings.append(Finding(
                department: .army,
                title: "\(army.name) is over-stacked at \(army.totalUnits) units",
                detail: "Only the ten strongest damage values count in a fight. Beyond roughly \(StrategyRules.fullEfficiencyStackSize * 2) units the extra mass mostly adds upkeep and marching time, not fighting power. Split it, or widen the front with it.",
                severity: .caution,
                confidence: 0.8,
                evidence: [army.id],
                proposal: Finding.OrderProposal(
                    objective: "Split \(army.name) into two balanced formations, each under \(StrategyRules.fullEfficiencyStackSize * 2) units.",
                    dedupeKey: "army.split.\(army.id.uuidString)",
                    affectedTargets: [army.name],
                    estimatedMinutes: 30,
                    expectedBenefit: "Two usable formations instead of one that fights below its strength.",
                    risk: "Split armies are easier to defeat in detail. Keep the halves close enough to support one another.",
                    steps: [
                        GuidedStep(instruction: "Select \(army.name).",
                                   location: "Map",
                                   expectedResult: "The army interface lists its units."),
                        GuidedStep(instruction: "Use Split Army, then distribute units so each half has anti-armour and anti-infantry coverage.",
                                   location: "Army interface",
                                   expectedResult: "Two armies exist where one did."),
                        GuidedStep(instruction: "Give each half a station or a march order.",
                                   location: "Map",
                                   expectedResult: "Neither half is left idle in the open."),
                    ]
                )
            ))
        }

        // 3. Doctrine counter: what the visible enemy army is made of, against
        //    what the player's army is made of.
        if let mismatch = counterMismatch(own: friendly, enemy: enemy) {
            findings.append(mismatch)
        }

        // 4. No intelligence at all on the enemy is itself a finding.
        if enemy.isEmpty && campaign.nation.dayOfGame > 2 {
            findings.append(Finding(
                department: .intelligence,
                title: "No enemy formations are on file",
                detail: "Nothing has been recorded about enemy armies. Every land recommendation from this department carries the same caveat until something is: it is advice about your army in isolation.",
                severity: .caution,
                confidence: 0.9,
                evidence: [],
                proposal: Finding.OrderProposal(
                    objective: "Collect intelligence on the nearest enemy nation before committing to an offensive.",
                    dedupeKey: "intel.no.enemy.\(campaign.nation.dayOfGame)",
                    affectedTargets: [],
                    estimatedMinutes: 10,
                    expectedBenefit: "Turns blind advice into advice grounded in what is actually opposite you.",
                    risk: "Espionage costs gold. Reconnaissance with fast units costs only time and fuel.",
                    steps: [
                        GuidedStep(instruction: "Send a fast unit — Armored Car or Motorized Infantry — towards the nearest enemy border.",
                                   location: "Map",
                                   expectedResult: "Enemy province centres and army markers become visible."),
                        GuidedStep(instruction: "Screenshot the enemy army panel for each formation you find.",
                                   location: "Map",
                                   expectedResult: "The panel shows unit types, counts and health."),
                        GuidedStep(instruction: "Import those screenshots here with Collect All Intelligence.",
                                   location: "War Cabinet",
                                   expectedResult: "Enemy formations appear in the Intelligence tab."),
                    ]
                )
            ))
        }

        return findings
    }

    /// Compares the armour mix of both sides and calls out a blind spot.
    private static func counterMismatch(own: [ArmyRecord], enemy: [ArmyRecord]) -> Finding? {
        guard !enemy.isEmpty else { return nil }

        func mix(_ armies: [ArmyRecord]) -> [ArmorClass: Int] {
            var counts: [ArmorClass: Int] = [:]
            for army in armies {
                for unit in army.units {
                    guard let record = UnitCatalogue.shared
                        .resolve(unit: unit.unit, level: unit.level, doctrine: army.doctrine).record else { continue }
                    counts[record.armorClass, default: 0] += unit.count
                }
            }
            return counts
        }

        let theirs = mix(enemy)
        guard !theirs.isEmpty else { return nil }

        let theirArmour = (theirs[.heavyArmor] ?? 0) + (theirs[.lightArmor] ?? 0)
        let ourAntiArmour = own.reduce(0) { total, army in
            total + army.units.reduce(0) { subtotal, unit in
                guard let record = UnitCatalogue.shared
                    .resolve(unit: unit.unit, level: unit.level, doctrine: army.doctrine).record else { return subtotal }
                let antiTank = record.combat.attack(against: .heavyArmor) + record.combat.attack(against: .lightArmor)
                let antiInfantry = record.combat.attack(against: .unarmored)
                // Count only units that are meaningfully better against armour
                // than against infantry — that is what makes them a counter.
                return subtotal + (antiTank > antiInfantry ? unit.count : 0)
            }
        }

        guard theirArmour >= 6, ourAntiArmour * 3 < theirArmour else { return nil }

        return Finding(
            department: .army,
            title: "Thin anti-armour against \(theirArmour) enemy armoured units",
            detail: "The enemy order of battle on file is heavily armoured. Your formations are strong against infantry but only lightly equipped to break armour. Tanks want Anti-Tank guns, Tank Destroyers, or aircraft carrying anti-armour ordnance.",
            severity: .critical,
            confidence: 0.65,
            evidence: enemy.map(\.id),
            proposal: Finding.OrderProposal(
                objective: "Raise anti-armour production before the next engagement: Anti-Tank guns or Tank Destroyers in the nearest Tank Plant or Ordnance Foundry.",
                dedupeKey: "army.antitank.\(enemy.count)",
                affectedTargets: enemy.map(\.name),
                estimatedMinutes: 240,
                expectedBenefit: "Closes the counter gap the enemy's composition opens.",
                risk: "Anti-Tank guns are poor attackers. They defend well and should not be marched into the open.",
                steps: [
                    GuidedStep(instruction: "Open the build menu in a city with an Ordnance Foundry or Tank Plant.",
                               location: "City build menu",
                               expectedResult: "Anti-Tank or Tank Destroyer is listed."),
                    GuidedStep(instruction: "Queue enough to make up the shortfall.",
                               location: "Build menu",
                               expectedResult: "The units appear in the city's production queue."),
                ]
            )
        )
    }
}

// MARK: - Industry

enum IndustryAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        guard !campaign.ownedProvinces.isEmpty else { return findings }

        // Cities whose buildings are known and not yet maxed.
        for province in campaign.ownedProvinces where province.isUrban {
            guard !province.buildings.isEmpty else { continue }
            let upgradable = province.buildings.filter { !$0.isMaxed && $0.level > 0 }
            guard !upgradable.isEmpty else { continue }
            // Recommend the industry building first when it is not maxed: the
            // wiki ties province output directly to its Industry level.
            let priority = upgradable.first { $0.name.lowercased().contains("industry") } ?? upgradable.first!

            findings.append(Finding(
                department: .industry,
                title: "\(province.name): \(priority.displayName)",
                detail: "\(priority.name) in \(province.name) is at level \(priority.level) of \(priority.maxLevel). Province output is multiplied by Industry level, so this upgrade pays back every hour of the round, not just once.",
                severity: .caution,
                confidence: 0.7,
                evidence: [province.id],
                proposal: Finding.OrderProposal(
                    objective: "Upgrade \(priority.name) to level \(priority.level + 1) in \(province.name).",
                    dedupeKey: "industry.\(province.name.lowercased()).\(priority.name.lowercased()).\(priority.level)",
                    affectedTargets: [province.name, priority.name],
                    estimatedMinutes: 240,
                    expectedBenefit: "Permanent increase to this province's output for the rest of the round.",
                    risk: "Construction competes with unit production for resources. Do not start it while a defensive emergency is running.",
                    steps: [
                        GuidedStep(instruction: "Select \(province.name) and open its buildings panel.",
                                   location: "Province panel",
                                   expectedResult: "The building list appears with current levels."),
                        GuidedStep(instruction: "Tap \(priority.name) and choose upgrade.",
                                   location: "Province panel",
                                   expectedResult: "The cost and construction time are shown for confirmation."),
                        GuidedStep(instruction: "Confirm the upgrade.",
                                   location: "Province panel",
                                   expectedResult: "\(priority.name) shows a construction timer."),
                    ]
                )
            ))
        }

        // Morale that is quietly costing production. Below the critical line it
        // is also the first step towards losing the province, and is reported
        // as critical rather than as a watch item.
        for province in campaign.ownedProvinces where province.morale < StrategyRules.watchMorale {
            let isCritical = province.morale < StrategyRules.criticalMorale
            findings.append(Finding(
                department: .industry,
                title: "\(province.name) morale at \(Int(province.morale))%",
                detail: isCritical
                    ? "Province output scales with morale, and at \(Int(province.morale))% this province is in uprising territory. It is producing a fraction of what its buildings are worth and is at risk of rising against you."
                    : "Province output scales with morale. At \(Int(province.morale))% this province is producing well below what its buildings are worth, and drifting towards uprising territory.",
                severity: isCritical ? .critical : .caution,
                confidence: 0.75,
                evidence: [province.id],
                proposal: Finding.OrderProposal(
                    objective: "Raise morale in \(province.name) back above \(Int(StrategyRules.watchMorale))%.",
                    dedupeKey: "morale.\(province.name.lowercased())",
                    affectedTargets: [province.name],
                    estimatedMinutes: 1440,
                    expectedBenefit: "Restores the province's full production.",
                    risk: "Gold-fuelled morale boosts are the fee option. Waiting for natural recovery costs only time.",
                    steps: [
                        GuidedStep(instruction: "Open \(province.name) and check for recent conquest or unrest.",
                                   location: "Province panel",
                                   expectedResult: "The morale trend and its cause are shown."),
                        GuidedStep(instruction: "If the province was recently taken, garrison it and let morale recover; otherwise use a morale boost.",
                                   location: "Province panel",
                                   expectedResult: "Morale begins rising at the next day change."),
                    ]
                )
            ))
        }

        return findings
    }
}

// MARK: - Production

enum ProductionAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        // Idle cities are pure waste: a production building with an empty queue
        // produces nothing for as long as it is empty.
        let citiesWithQueues = Set(campaign.production.map { $0.cityName.lowercased() })
        let knownCities = campaign.ownedProvinces.filter { $0.isUrban && $0.provenance.isUsable }

        for city in knownCities where !citiesWithQueues.contains(city.name.lowercased()) {
            findings.append(Finding(
                department: .production,
                title: "\(city.name) has an empty production queue",
                detail: "No production was recorded in \(city.name). Every hour an empty queue runs is output the round does not get back.",
                severity: .caution,
                confidence: 0.6,
                evidence: [city.id],
                proposal: Finding.OrderProposal(
                    objective: "Queue units in \(city.name)'s production buildings.",
                    dedupeKey: "production.idle.\(city.name.lowercased())",
                    affectedTargets: [city.name],
                    estimatedMinutes: 15,
                    expectedBenefit: "Converts idle capacity into formations.",
                    risk: "Queueing units you do not need spends upkeep. Queue what the army plan calls for.",
                    steps: [
                        GuidedStep(instruction: "Select \(city.name) and open the build menu.",
                                   location: "City build menu",
                                   expectedResult: "Available units are listed by production building."),
                        GuidedStep(instruction: "Queue units until each production building is busy.",
                                   location: "Build menu",
                                   expectedResult: "Each building shows a queue and a finish time."),
                    ]
                )
            ))
        }

        // Resource starvation: a shortage of a resource the army plan needs.
        if let shortage = resourceShortage(campaign) {
            findings.append(shortage)
        }

        // The market panel, when it has been read, turns a shortage into a
        // purchase the player can actually make.
        findings += marketBuying(campaign)

        return findings
    }

    /// The resources the economy reads as short on the recorded figures.
    private static func shortResources(_ campaign: Campaign) -> [ResourceType] {
        let economy = campaign.economy
        guard economy.provenance.isUsable, !economy.stock.isEmpty else { return [] }

        var short: [ResourceType] = []
        for resource in ResourceType.stockpiled {
            guard let stock = economy.stock(resource),
                  let income = economy.income(resource) else { continue }
            if income <= 0 && stock < 1000 {
                short.append(resource)
                continue
            }
            guard let hours = StrategyRules.hoursRemaining(stock: stock, income: income) else { continue }
            if hours < StrategyRules.shortageHours {
                short.append(resource)
            }
        }
        return short
    }

    /// Buying advice from the market panel, for resources the economy reads
    /// as short.
    ///
    /// Only an offer that was actually read is named, and the cheapest per
    /// unit is chosen. With no market offers the production advice is exactly
    /// what it was before the market was read.
    private static func marketBuying(_ campaign: Campaign) -> [Finding] {
        let short = shortResources(campaign)
        guard !short.isEmpty else { return [] }

        var findings: [Finding] = []
        for resource in short {
            let offers = campaign.market.filter {
                $0.resource == resource && $0.direction == .buy && $0.quantity > 0
            }
            guard let offer = offers.min(by: {
                $0.price / $0.quantity < $1.price / $1.quantity
            }) else { continue }

            let quantity = StrategyRules.compactFigure(offer.quantity)
            let price = StrategyRules.compactFigure(offer.price)
            findings.append(Finding(
                department: .production,
                title: "Buy \(resource.displayName) on the market",
                detail: "\(resource.displayName) is short at the recorded income. The market shows an offer to buy \(quantity) \(resource.displayName) for \(price) — the cheapest per unit on file.",
                severity: .caution,
                confidence: 0.8,
                evidence: [offer.id],
                proposal: Finding.OrderProposal(
                    objective: "Buy \(resource.displayName) from the market offer at \(price).",
                    dedupeKey: "market.buy.\(resource.rawValue)",
                    affectedTargets: [resource.displayName],
                    estimatedMinutes: 5,
                    expectedBenefit: "Covers the shortfall from an offer that is actually listed.",
                    risk: "The offer may be taken before you reach it. Check the price per unit against other offers before committing.",
                    steps: [
                        GuidedStep(instruction: "Open the stock market and select the offer for \(resource.displayName).",
                                   location: "Market",
                                   expectedResult: "The offer's quantity and price are shown for confirmation."),
                        GuidedStep(instruction: "Buy the offer and confirm the stock bar rose.",
                                   location: "Market",
                                   expectedResult: "The resource bar shows the increased stock."),
                    ]
                )
            ))
        }
        return findings
    }

    private static func resourceShortage(_ campaign: Campaign) -> Finding? {
        let economy = campaign.economy
        guard economy.provenance.isUsable, !economy.stock.isEmpty else { return nil }

        var worst: (resource: ResourceType, hours: Double)?
        for resource in ResourceType.stockpiled {
            guard let stock = economy.stock(resource),
                  let income = economy.income(resource) else { continue }
            guard let hours = StrategyRules.hoursRemaining(stock: stock, income: income) else { continue }
            // Only a deficit counts as a shortage.
            if income <= 0 && stock < 1000 {
                worst = (resource, 0)
                continue
            }
            if hours < StrategyRules.shortageHours, hours < (worst?.hours ?? .infinity) {
                worst = (resource, hours)
            }
        }

        guard let worst else { return nil }

        return Finding(
            department: .production,
            title: "\(worst.resource.displayName) runs out in \(Int(worst.hours)) hours",
            detail: "At the recorded income rate, \(worst.resource.displayName) stock is exhausted in about \(Int(worst.hours)) hours. Production that stalls mid-queue still costs the upkeep it had already begun.",
            severity: worst.hours < 2 ? .critical : .caution,
            confidence: 0.85,
            evidence: [],
            proposal: Finding.OrderProposal(
                objective: "Restore \(worst.resource.displayName) supply before the stock runs out.",
                dedupeKey: "production.shortage.\(worst.resource.rawValue)",
                affectedTargets: [],
                estimatedMinutes: 30,
                expectedBenefit: "Keeps production and upkeep running without interruption.",
                risk: "Buying on the market costs money and a fee; selling another resource may create a second shortage.",
                steps: [
                    GuidedStep(instruction: "Open the stock market and check the offers for \(worst.resource.displayName).",
                               location: "Market",
                               expectedResult: "Offers are listed cheapest first."),
                    GuidedStep(instruction: "Buy enough to cover 24 hours of consumption, or sell a surplus resource to raise the money.",
                               location: "Market",
                               expectedResult: "The resource bar shows the increased stock."),
                ]
            )
        )
    }
}

// MARK: - Logistics

enum LogisticsAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        // Armies in enemy territory far from home are the ones that get cut off.
        for army in campaign.friendlyArmies where army.terrain == .enemyTerritory {
            findings.append(Finding(
                department: .logistics,
                title: "\(army.name) is operating in enemy territory",
                detail: "Land units move at half speed in enemy territory and cannot be reinforced as quickly. An army this far forward needs either a clear line home or enough strength to take the province centre it is standing on.",
                severity: .caution,
                confidence: 0.7,
                evidence: [army.id],
                proposal: Finding.OrderProposal(
                    objective: "Confirm \(army.name) either takes its province centre or has a withdrawal route.",
                    dedupeKey: "logistics.exposed.\(army.id.uuidString)",
                    affectedTargets: [army.name],
                    estimatedMinutes: 60,
                    expectedBenefit: "Prevents a formation being surrounded while out of supply.",
                    risk: "Withdrawing forfeits ground already paid for. Reinforcing commits more units to the salient.",
                    steps: [
                        GuidedStep(instruction: "Select \(army.name) and read its arrival and combat status.",
                                   location: "Army interface",
                                   expectedResult: "The panel shows whether it is attacking, defending or idle."),
                        GuidedStep(instruction: "Check the provinces between it and your nearest city.",
                                   location: "Map",
                                   expectedResult: "You can name the route a reinforcement would take."),
                    ]
                )
            ))
        }

        // Movement orders that have already passed their arrival time are stale
        // records, not live orders, and should be re-observed rather than trusted.
        let stale = campaign.friendlyArmies.filter { army in
            guard let arrival = army.arrivalAt else { return false }
            return arrival < Date().addingTimeInterval(-3600)
        }
        if !stale.isEmpty {
            findings.append(Finding(
                department: .logistics,
                title: "\(stale.count) movement record\(stale.count == 1 ? "" : "s") are out of date",
                detail: "These armies were recorded with an arrival time that has passed. Their position on file is no longer what the game shows.",
                severity: .unknown,
                confidence: 0.6,
                evidence: stale.map(\.id),
                proposal: nil
            ))
        }

        // The market panel, when it has been read, turns a surplus into a
        // sale the player can actually make.
        findings += marketSelling(campaign)

        return findings
    }

    /// The resources the economy reads as in surplus: stock above the
    /// surplus hours of income, while income is positive.
    private static func surplusResources(_ campaign: Campaign) -> [(resource: ResourceType, hours: Double)] {
        let economy = campaign.economy
        guard economy.provenance.isUsable, !economy.stock.isEmpty else { return [] }

        var surplus: [(resource: ResourceType, hours: Double)] = []
        for resource in ResourceType.stockpiled {
            guard let stock = economy.stock(resource),
                  let income = economy.income(resource), income > 0 else { continue }
            let hours = stock / income
            if hours >= StrategyRules.surplusHours {
                surplus.append((resource, hours))
            }
        }
        return surplus
    }

    /// Selling advice from the market panel, for resources sitting in
    /// surplus.
    ///
    /// Only an offer that was actually read is named, and the best price per
    /// unit is chosen. With no market offers the logistics advice is exactly
    /// what it was before the market was read.
    private static func marketSelling(_ campaign: Campaign) -> [Finding] {
        let surplus = surplusResources(campaign)
        guard !surplus.isEmpty else { return [] }

        var findings: [Finding] = []
        for (resource, hours) in surplus {
            let offers = campaign.market.filter {
                $0.resource == resource && $0.direction == .sell && $0.quantity > 0
            }
            guard let offer = offers.max(by: {
                $0.price / $0.quantity < $1.price / $1.quantity
            }) else { continue }

            let quantity = StrategyRules.compactFigure(offer.quantity)
            let price = StrategyRules.compactFigure(offer.price)
            findings.append(Finding(
                department: .logistics,
                title: "Sell surplus \(resource.displayName) on the market",
                detail: "\(resource.displayName) stock is at \(Int(hours)) hours of income, above the \(Int(StrategyRules.surplusHours))-hour surplus line. The market shows an offer to sell \(quantity) \(resource.displayName) for \(price) — the best price per unit on file.",
                severity: .sound,
                confidence: 0.7,
                evidence: [offer.id],
                proposal: Finding.OrderProposal(
                    objective: "Sell surplus \(resource.displayName) into the market offer at \(price).",
                    dedupeKey: "market.sell.\(resource.rawValue)",
                    affectedTargets: [resource.displayName],
                    estimatedMinutes: 5,
                    expectedBenefit: "Turns stock above what production needs into money without slowing output.",
                    risk: "Selling lowers the stock. Keep a reserve above the shortage line in case income falls.",
                    steps: [
                        GuidedStep(instruction: "Open the stock market and select the offer to sell \(resource.displayName).",
                                   location: "Market",
                                   expectedResult: "The offer's quantity and price are shown for confirmation."),
                        GuidedStep(instruction: "Sell the offer and confirm the stock bar still holds a reserve.",
                                   location: "Market",
                                   expectedResult: "Money rises and the stock stays above the shortage line."),
                    ]
                )
            ))
        }
        return findings
    }
}

// MARK: - Intelligence

enum IntelligenceAdvisor {

    static func findings(for campaign: Campaign, now: Date = Date()) -> [Finding] {
        var findings: [Finding] = []

        let confirmed = campaign.intel.filter(\.isConfirmed)
        let inferred = campaign.intel.filter { !$0.isConfirmed }

        if campaign.intel.isEmpty && campaign.nation.dayOfGame > 1 {
            findings.append(Finding(
                department: .intelligence,
                title: "No intelligence has been recorded",
                detail: "The cabinet is advising without a single observation about the enemy. Everything below should be read as a plan, not a response.",
                severity: .critical,
                confidence: 1.0,
                evidence: [],
                proposal: nil
            ))
        }

        if !inferred.isEmpty {
            findings.append(Finding(
                department: .intelligence,
                title: "\(inferred.count) item\(inferred.count == 1 ? "" : "s") rest on inference, not observation",
                detail: "These were reasoned out rather than seen. They are kept, marked, and never counted as a sighting when the cabinet weighs an attack.",
                severity: .caution,
                confidence: 1.0,
                evidence: inferred.map(\.id),
                proposal: nil
            ))
        }

        if let last = campaign.lastCollection, now.timeIntervalSince(last.endedAt) > StrategyRules.intelligenceFreshness {
            findings.append(Finding(
                department: .intelligence,
                title: "Intelligence is over \(Int(now.timeIntervalSince(last.endedAt) / 3600)) hours old",
                detail: "Armies move. Any recommendation about the enemy's position is now a recommendation about where it used to be.",
                severity: .caution,
                confidence: 1.0,
                evidence: [],
                proposal: Finding.OrderProposal(
                    objective: "Run a fresh collection before acting on any enemy-facing recommendation.",
                    dedupeKey: "intel.stale.\(Int(now.timeIntervalSince(last.endedAt) / 3600))",
                    affectedTargets: [],
                    estimatedMinutes: 5,
                    expectedBenefit: "Restores the cabinet's picture of the enemy.",
                    risk: "None. Collection is read-only.",
                    steps: [
                        GuidedStep(instruction: "Open the map screen showing your front line.",
                                   location: "Map",
                                   expectedResult: "Enemy armies and province centres are visible."),
                        GuidedStep(instruction: "Take a screenshot and import it with Collect All Intelligence.",
                                   location: "War Cabinet",
                                   expectedResult: "New observations replace the stale ones."),
                    ]
                )
            ))
        }

        let confirmedCount = confirmed.count
        if confirmedCount > 0 {
            findings.append(Finding(
                department: .intelligence,
                title: "\(confirmedCount) confirmed observation\(confirmedCount == 1 ? "" : "s") on file",
                detail: "Direct sightings and espionage reports, which the cabinet is willing to reason from.",
                severity: .sound,
                confidence: 1.0,
                evidence: confirmed.map(\.id),
                proposal: nil
            ))
        }

        return findings
    }
}

// MARK: - Research

enum ResearchAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        findings += observationFindings(for: campaign)

        guard !campaign.friendlyArmies.isEmpty else { return findings }

        // Find the lowest unit level in service. Modernising is almost always
        // worth more than adding more obsolete units.
        var lowest: (unit: String, level: Int, count: Int)?
        for army in campaign.friendlyArmies {
            for unit in army.units {
                guard let record = UnitCatalogue.shared
                    .resolve(unit: unit.unit, level: unit.level, doctrine: army.doctrine).record else { continue }
                // Boosters cannot be researched, so advising research on them
                // would be advice the player cannot act on.
                guard !record.isBoosterOnly else { continue }
                if let current = lowest {
                    if unit.level < current.level || (unit.level == current.level && unit.count > current.count) {
                        lowest = (unit.unit, unit.level, unit.count)
                    }
                } else {
                    lowest = (unit.unit, unit.level, unit.count)
                }
            }
        }

        guard let lowest else { return findings }

        let best = UnitCatalogue.shared.highestLevel(of: lowest.unit) ?? lowest.level
        guard best > lowest.level else { return findings }

        let currentRecord = UnitCatalogue.shared
            .resolve(unit: lowest.unit, level: lowest.level, doctrine: campaign.nation.doctrine).record
        let targetRecord = UnitCatalogue.shared
            .resolve(unit: lowest.unit, level: best, doctrine: campaign.nation.doctrine).record

        let hpGain: String
        if let currentRecord, let targetRecord, currentRecord.hitpoints > 0 {
            let percent = (targetRecord.hitpoints / currentRecord.hitpoints - 1) * 100
            hpGain = String(format: "%.0f%% more hitpoints", percent)
        } else {
            hpGain = "more hitpoints"
        }

        findings.append(Finding(
            department: .research,
            title: "\(lowest.unit) is still at level \(lowest.level)",
            detail: "\(lowest.count) \(lowest.unit) at level \(lowest.level) are in service. Researching up to level \(best) gives \(hpGain) and better damage, and existing units can be upgraded in the field afterwards. This is usually the cheapest strength available.",
            severity: .caution,
            confidence: 0.7,
            evidence: [],
            proposal: Finding.OrderProposal(
                objective: "Research \(lowest.unit) to a higher level, then upgrade the units already in service.",
                dedupeKey: "research.\(lowest.unit.lowercased()).\(lowest.level)",
                affectedTargets: [lowest.unit],
                estimatedMinutes: 600,
                expectedBenefit: "Raises the combat value of units you have already paid for.",
                risk: "Research occupies one of only two slots. An upgrade you need now beats a level you will reach anyway.",
                steps: [
                    GuidedStep(instruction: "Open the research panel and select the \(UnitCatalogue.shared.categoryOf(lowest.unit)?.rawValue ?? "matching") category.",
                               location: "Research panel",
                               expectedResult: "The research tree for that category is shown."),
                    GuidedStep(instruction: "Select the next available level of \(lowest.unit) and start it.",
                               location: "Research panel",
                               expectedResult: "A research timer appears in one of the two slots."),
                    GuidedStep(instruction: "Once complete, select each army containing \(lowest.unit) and use Upgrade.",
                               location: "Army interface",
                               expectedResult: "Units show the new level icon."),
                ]
            )
        ))

        return findings
    }

    /// Advice from the research tree itself, when its entries have been read.
    ///
    /// The department advises from what the panel showed: the next level that
    /// can be started now, with its day of availability and cost. An entry
    /// whose day is still ahead is reported as upcoming, not as available.
    /// Without entries on file this stays silent and falls back to the order of
    /// battle.
    private static func observationFindings(for campaign: Campaign) -> [Finding] {
        let day = campaign.nation.dayOfGame
        let entries = campaign.research.sorted {
            if $0.dayOfAvailability != $1.dayOfAvailability {
                return $0.dayOfAvailability < $1.dayOfAvailability
            }
            if $0.unit != $1.unit { return $0.unit < $1.unit }
            return $0.level < $1.level
        }
        guard !entries.isEmpty else { return [] }

        func costText(_ cost: [ResourceType: Double]) -> String {
            cost.sorted { $0.key.displayName < $1.key.displayName }
                .map { "\($0.key.displayName) \(Int($0.value))" }
                .joined(separator: ", ")
        }

        var findings: [Finding] = []

        if let next = entries.first(where: { $0.dayOfAvailability <= day }) {
            findings.append(Finding(
                department: .research,
                title: "\(next.unit) level \(next.level) is available to research",
                detail: "The research tree shows \(next.unit) at level \(next.level), available from day \(next.dayOfAvailability). Its cost is \(costText(next.cost)). Starting it fills one of your two research slots.",
                severity: .caution,
                confidence: 0.8,
                evidence: [next.id],
                proposal: Finding.OrderProposal(
                    objective: "Start research on \(next.unit) level \(next.level).",
                    dedupeKey: "research.observed.\(next.unit.lowercased()).\(next.level)",
                    affectedTargets: [next.unit],
                    estimatedMinutes: 5,
                    expectedBenefit: "Puts a research slot to work on the next level of \(next.unit).",
                    risk: "Research occupies one of only two slots. \(costText(next.cost)) is spent from stock before the level can be used.",
                    steps: [
                        GuidedStep(instruction: "Open the research panel and select the \(UnitCatalogue.shared.categoryOf(next.unit)?.rawValue ?? "matching") category.",
                                   location: "Research panel",
                                   expectedResult: "The research tree for that category is shown."),
                        GuidedStep(instruction: "Select level \(next.level) of \(next.unit) and start it.",
                                   location: "Research panel",
                                   expectedResult: "A research timer appears in one of the two slots."),
                    ]
                )
            ))
        }

        let upcoming = entries.filter { $0.dayOfAvailability > day }
        if let first = upcoming.first {
            let list = upcoming.prefix(3).map { "\($0.unit) level \($0.level) on day \($0.dayOfAvailability)" }.joined(separator: ", ")
            findings.append(Finding(
                department: .research,
                title: "\(upcoming.count) research entr\(upcoming.count == 1 ? "y is" : "ies are") not yet available",
                detail: "The research tree shows \(list). Nothing can be started for these until their day of availability, so no slot is being wasted on them yet.",
                severity: .sound,
                confidence: 0.8,
                evidence: upcoming.prefix(3).map(\.id),
                proposal: nil
            ))
        }

        return findings
    }
}

// MARK: - Air and Naval

enum AirAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        let enemyAir = campaign.enemyArmies.reduce(0) { total, army in
            total + army.units.reduce(0) { subtotal, unit in
                guard let record = UnitCatalogue.shared
                    .resolve(unit: unit.unit, level: unit.level, doctrine: army.doctrine).record else { return subtotal }
                return subtotal + (record.armorClass == .airplane ? unit.count : 0)
            }
        }

        let ownInterceptor = campaign.friendlyArmies.reduce(0) { total, army in
            total + army.units.filter { $0.unit == "Interceptor" || $0.unit == "Rocket Fighter" }
                .reduce(0) { $0 + $1.count }
        }

        let ownAntiAir = campaign.friendlyArmies.reduce(0) { total, army in
            total + army.units.filter { $0.unit == "Anti Air" || $0.unit == "SP Anti Air" }
                .reduce(0) { $0 + $1.count }
        }

        if enemyAir > 0 && ownInterceptor + ownAntiAir == 0 {
            findings.append(Finding(
                department: .air,
                title: "\(enemyAir) enemy aircraft with no answer on file",
                detail: "Enemy air is on record, and nothing in your order of battle is built to meet it. Interceptors deal with aircraft; Anti-Air covers an army in place. Without either, enemy bombers attack with impunity.",
                severity: .critical,
                confidence: 0.7,
                evidence: campaign.enemyArmies.map(\.id),
                proposal: Finding.OrderProposal(
                    objective: "Establish air defence: Interceptors for reach, Anti-Air for the cities they will bomb.",
                    dedupeKey: "air.defence.\(enemyAir)",
                    affectedTargets: [],
                    estimatedMinutes: 300,
                    expectedBenefit: "Turn enemy air strikes from free damage into a cost.",
                    risk: "Interceptors need an Aircraft Factory and an airbase in range. Anti-Air is slower to move but needs no runway.",
                    steps: [
                        GuidedStep(instruction: "Check which cities have an Aircraft Factory.",
                                   location: "Map",
                                   expectedResult: "Eligible cities are identified."),
                        GuidedStep(instruction: "Queue Interceptors there, and Anti-Air in the cities nearest the enemy air.",
                                   location: "Build menu",
                                   expectedResult: "Both appear in production queues."),
                        GuidedStep(instruction: "Set an aircraft to Patrol over the threatened city once it is built.",
                                   location: "Army interface",
                                   expectedResult: "A patrol circle appears on the map."),
                    ]
                )
            ))
        }

        if ownInterceptor == 0 && ownAntiAir > 0 {
            findings.append(Finding(
                department: .air,
                title: "Anti-Air only, no interceptors",
                detail: "Anti-Air defends where it stands. Without interceptors there is nothing that can reach an enemy bomber before it strikes or chase one that has struck.",
                severity: .caution,
                confidence: 0.6,
                evidence: [],
                proposal: nil
            ))
        }

        return findings
    }
}

enum NavalAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        let transports = campaign.friendlyArmies.filter { army in
            army.units.contains { $0.unit == "Transport Ship" }
        }
        let escorts = campaign.friendlyArmies.filter { army in
            army.units.contains { ["Destroyer", "Cruiser", "Battleship", "Submarine"].contains($0.unit) }
        }

        if !transports.isEmpty && escorts.isEmpty {
            findings.append(Finding(
                department: .naval,
                title: "Landings are unescorted",
                detail: "Transport ships in use with no warship on file. Transports have almost no damage of their own; a single submarine can end a landing.",
                severity: .critical,
                confidence: 0.65,
                evidence: transports.map(\.id),
                proposal: Finding.OrderProposal(
                    objective: "Escort every transport group with at least one Destroyer, and keep it with them for the whole crossing.",
                    dedupeKey: "naval.escort.\(transports.count)",
                    affectedTargets: transports.map(\.name),
                    estimatedMinutes: 240,
                    expectedBenefit: "Turns a defenceless convoy into one that can survive contact.",
                    risk: "Destroyers are the anti-submarine answer; a landing facing surface ships needs a Cruiser or Battleship instead.",
                    steps: [
                        GuidedStep(instruction: "Check which city has a Naval Base that can build Destroyers.",
                                   location: "Build menu",
                                   expectedResult: "A production source is identified."),
                        GuidedStep(instruction: "Queue a Destroyer and set its destination to the transport group's landing province.",
                                   location: "Map",
                                   expectedResult: "The warship's course joins the convoy's."),
                    ]
                )
            ))
        }

        return findings
    }
}

// MARK: - Diplomacy

enum DiplomacyAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        // Diplomacy advice without knowledge of the diplomatic map would be
        // invented, so this stays quiet until something is recorded.
        let diplomaticIntel = campaign.intel.filter { $0.source == .espionageReport || $0.source == .sharedIntelligence }
        guard !diplomaticIntel.isEmpty || !campaign.diplomacy.isEmpty else {
            return [Finding(
                department: .diplomacy,
                title: "No diplomatic picture on file",
                detail: "Coalition membership, treaties and neighbours are not recorded. Any alliance advice would be guesswork, so none is offered until the diplomacy screen has been imported.",
                severity: .unknown,
                confidence: 1.0,
                evidence: [],
                proposal: Finding.OrderProposal(
                    objective: "Import the diplomacy screen so the cabinet can see who is aligned with whom.",
                    dedupeKey: "diplomacy.import",
                    affectedTargets: [],
                    estimatedMinutes: 5,
                    expectedBenefit: "Unlocks coalition and treaty advice grounded in the game rather than assumption.",
                    risk: "None. Reading the diplomacy screen changes nothing in the game.",
                    steps: [
                        GuidedStep(instruction: "Open the diplomacy list from the More menu.",
                                   location: "Diplomacy",
                                   expectedResult: "Every nation is listed with its relation to you."),
                        GuidedStep(instruction: "Screenshot the list and import it with Collect All Intelligence.",
                                   location: "War Cabinet",
                                   expectedResult: "Relations appear in the Intelligence tab."),
                    ]
                )
            )]
        }

        if !campaign.diplomacy.isEmpty {
            findings += relationFindings(campaign.diplomacy)
        }

        if !diplomaticIntel.isEmpty {
            findings.append(Finding(
                department: .diplomacy,
                title: "\(diplomaticIntel.count) diplomatic report\(diplomaticIntel.count == 1 ? "" : "s") on file",
                detail: "Treaties and relations from espionage and shared intelligence. Read these before accepting any offensive plan that assumes a quiet border.",
                severity: .sound,
                confidence: 0.8,
                evidence: diplomaticIntel.map(\.id),
                proposal: nil
            ))
        }

        return findings
    }

    /// Advice from the diplomacy list itself, when its nations have been read.
    private static func relationFindings(_ relations: [DiplomacyEntry]) -> [Finding] {
        var findings: [Finding] = []

        let wars = relations.filter { $0.relation == .war }.sorted { $0.nation < $1.nation }
        if !wars.isEmpty {
            findings.append(Finding(
                department: .diplomacy,
                title: "At war with \(wars.map(\.nation).joined(separator: ", "))",
                detail: "The diplomacy list shows \(wars.count == 1 ? "a war" : "wars") with \(wars.map(\.nation).joined(separator: ", ")). Check the front with each before assuming a quiet border.",
                severity: .critical,
                confidence: 0.9,
                evidence: wars.map(\.id),
                proposal: nil
            ))
        }

        let allies = relations.filter { $0.relation == .coalition || $0.relation == .alliance }
            .sorted { $0.nation < $1.nation }
        if !allies.isEmpty {
            findings.append(Finding(
                department: .diplomacy,
                title: "Aligned with \(allies.map(\.nation).joined(separator: ", "))",
                detail: "The diplomacy list shows coalition or alliance with \(allies.map(\.nation).joined(separator: ", ")). Their wars are yours to weigh before you commit to a front.",
                severity: .sound,
                confidence: 0.9,
                evidence: allies.map(\.id),
                proposal: nil
            ))
        }

        let others = relations.filter { $0.relation != .war && $0.relation != .coalition && $0.relation != .alliance }
        if !others.isEmpty {
            let list = others.sorted { $0.nation < $1.nation }
                .map { "\($0.nation) (\($0.relation.rawValue))" }
                .joined(separator: ", ")
            findings.append(Finding(
                department: .diplomacy,
                title: "\(others.count) further relation\(others.count == 1 ? "" : "s") on file",
                detail: "The diplomacy list also shows \(list).",
                severity: .sound,
                confidence: 0.9,
                evidence: others.map(\.id),
                proposal: nil
            ))
        }

        return findings
    }
}

// MARK: - Strategic planning

enum PlanningAdvisor {

    static func findings(for campaign: Campaign) -> [Finding] {
        var findings: [Finding] = []

        // Phase advice follows the game's own rhythm: early rounds are about
        // economy and research, later ones about mass and reach.
        let day = campaign.nation.dayOfGame
        let phase: String
        let advice: String
        switch day {
        case 0...5:
            phase = "Opening"
            advice = "Rounds are decided by the shape of the economy, not by battles. Industry levels and research started now compound for every day that follows."
        case 6...20:
            phase = "Consolidation"
            advice = "Production is running. This is the window to convert surplus into formations before the first serious offensives, and to garrison what is worth holding."
        case 21...45:
            phase = "Contest"
            advice = "Coalitions have formed and fronts are active. Momentum matters more than breadth: take and hold, rather than raid widely."
        default:
            phase = "Endgame"
            advice = "Victory points decide this. Every province you hold at the end counts the same whether it was won in week one or week nine."
        }

        findings.append(Finding(
            department: .strategicPlanning,
            title: "Day \(day): \(phase) phase",
            detail: advice,
            severity: .sound,
            confidence: 0.8,
            evidence: [],
            proposal: nil
        ))

        if campaign.objectives.isEmpty {
            findings.append(Finding(
                department: .strategicPlanning,
                title: "No campaign objective declared",
                detail: "Without a stated objective the departments optimise against each other: Industry builds, Army attacks, Logistics complains. Set one under Supreme Command.",
                severity: .caution,
                confidence: 1.0,
                evidence: [],
                proposal: nil
            ))
        } else {
            findings.append(Finding(
                department: .strategicPlanning,
                title: "Standing objective: \(campaign.objectives.first ?? "")",
                detail: campaign.objectives.count > 1
                    ? "Plus \(campaign.objectives.count - 1) further objective\(campaign.objectives.count == 2 ? "" : "s") in force."
                    : "Every department is reading this before it advises.",
                severity: .sound,
                confidence: 1.0,
                evidence: [],
                proposal: nil
            ))
        }

        return findings
    }
}
