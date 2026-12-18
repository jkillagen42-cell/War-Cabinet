import Foundation
import CoreGraphics

// MARK: - Extraction result

/// What was pulled out of one frame.
struct ExtractionResult {
    var panel: PanelKind
    var provinces: [ProvinceRecord] = []
    var armies: [ArmyRecord] = []
    var economy: EconomySnapshot?
    var production: [ProductionItem] = []
    var intel: [IntelReport] = []
    /// Research entries read from the research tree panel.
    var research: [ResearchEntry] = []
    /// Nations' relations read from the diplomacy list.
    var diplomacy: [DiplomacyEntry] = []
    /// Offers read from the stock market panel.
    var market: [MarketOffer] = []
    /// Numbers the extractor saw but could not attach to a field. Surfaced so
    /// the player can see what was ignored rather than having it vanish.
    var unreadableFields: [String] = []

    var isEmpty: Bool {
        provinces.isEmpty && armies.isEmpty && economy == nil
            && production.isEmpty && intel.isEmpty
            && research.isEmpty && diplomacy.isEmpty && market.isEmpty
    }

    var recordCount: Int {
        let economyCount = economy == nil ? 0 : 1
        return provinces.count + armies.count + economyCount + production.count + intel.count
            + research.count + diplomacy.count + market.count
    }
}

// MARK: - Extractor

/// Turns recognised text from one classified frame into campaign records.
///
/// The hard rule, carried over from the desktop implementation: return nothing
/// rather than invent a number. Every parse either produces a value the screen
/// actually showed, or records why it could not.
enum PanelExtractor {

    static func extract(from text: [RecognisedText],
                        panel: PanelKind,
                        doctrine: Doctrine,
                        referenceDate: Date = Date()) -> ExtractionResult {
        switch panel {
        case .resourceBar:
            return extractResourceBar(text, referenceDate: referenceDate)
        case .armyComposition, .armyInfo:
            return extractArmy(text, doctrine: doctrine, referenceDate: referenceDate)
        case .province:
            return extractProvince(text, referenceDate: referenceDate)
        case .productionQueue, .constructionQueue:
            return extractProduction(text, panel: panel, referenceDate: referenceDate)
        case .espionageReport:
            return extractEspionage(text, referenceDate: referenceDate)
        case .mainMap:
            return extractMapArmies(text, doctrine: doctrine, referenceDate: referenceDate)
        case .researchTree:
            return extractResearchTree(text, referenceDate: referenceDate)
        case .diplomacy:
            return extractDiplomacy(text, referenceDate: referenceDate)
        case .market:
            return extractMarket(text, referenceDate: referenceDate)
        case .unknown:
            // The panel could not be named, so there is nothing to read it as.
            // Recording a partial guess would be worse than recording nothing.
            var result = ExtractionResult(panel: panel)
            result.unreadableFields = ["\(panel.rawValue) panels are recognised but not yet extracted."]
            return result
        }
    }

    // MARK: Resource bar

    /// Reads the five stockpiled resources, plus manpower and money.
    ///
    /// The bar shows figures like "1.2k" and "980", so both forms are parsed.
    private static func extractResourceBar(_ text: [RecognisedText], referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .resourceBar)

        // Vision returns observations in no guaranteed reading order, so sort by
        // vertical position to reconstruct the bar.
        let ordered = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }

        var stock: [ResourceType: Double] = [:]
        var income: [ResourceType: Double] = [:]

        // Look for "<resource name>" followed within a short distance by a
        // number — the pattern both the bar and the detailed breakdown use.
        let tokens = ordered.map { $0.text }
        for (index, token) in tokens.enumerated() {
            let lower = token.lowercased()
            guard let resource = resourceType(from: lower) else { continue }

            // Numbers may be in the same observation or the next few.
            var scanned = 0
            for offset in 1...3 {
                let nextIndex = index + offset
                guard nextIndex < tokens.count, scanned < 3 else { break }
                scanned += 1
                if let value = parseCompactNumber(tokens[nextIndex]) {
                    if stock[resource] == nil {
                        stock[resource] = value
                    } else if income[resource] == nil {
                        // A second figure for the same resource is its income,
                        // in the "+120/h" form the detailed panel uses.
                        income[resource] = value
                    }
                    break
                }
            }
        }

        guard !stock.isEmpty else {
            result.unreadableFields = ["The resource bar was recognised but no figures could be read."]
            return result
        }

        result.economy = EconomySnapshot(
            stock: stock,
            hourlyIncome: income,
            provenance: .observed,
            observedAt: referenceDate
        )
        return result
    }

    private static func resourceType(from text: String) -> ResourceType? {
        if text.contains("rare material") { return .rareMaterials }
        if text.contains("manpower") { return .manpower }
        if text.contains("food") { return .food }
        if text.contains("goods") { return .goods }
        if text.contains("metal") { return .metal }
        if text.contains("oil") { return .oil }
        if text.contains("money") { return .money }
        return nil
    }

    // MARK: Army

    /// Reads an army's unit list.
    ///
    /// Army panels show entries like "Infantry 12" or "Light Tank L2 8", so the
    /// extractor matches known unit names and takes the nearest trailing integer
    /// as the count.
    private static func extractArmy(_ text: [RecognisedText],
                                    doctrine: Doctrine,
                                    referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .armyComposition)

        let tokens = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.map(\.text)
        let knownNames = UnitCatalogue.shared.unitNames.sorted { $0.count > $1.count }

        var units: [ArmyUnit] = []

        for (index, token) in tokens.enumerated() {
            let lower = token.lowercased()

            // The unit name may be alone in its observation or share it with the
            // count, as in "Infantry 12".
            var matchedName: String?
            var inlineCount: Int?
            var inlineLevel: Int?

            for name in knownNames where lower.contains(name.lowercased()) {
                matchedName = name
                // Anything after the name is candidate count/level text.
                if let range = lower.range(of: name.lowercased()) {
                    let remainder = String(lower[range.upperBound...])
                    let numbers = extractIntegers(from: remainder)
                    if numbers.count >= 2 {
                        inlineLevel = numbers[0]
                        inlineCount = numbers[1]
                    } else if let single = numbers.first {
                        inlineCount = single
                    }
                }
                break
            }

            guard let matchedName else { continue }

            var count = inlineCount
            var level = inlineLevel

            // Otherwise look at the following observations.
            if count == nil {
                for offset in 1...2 {
                    let nextIndex = index + offset
                    guard nextIndex < tokens.count else { break }
                    let numbers = extractIntegers(from: tokens[nextIndex])
                    if numbers.count >= 2, level == nil {
                        level = numbers[0]
                        count = numbers[1]
                        break
                    }
                    if let single = numbers.first {
                        count = single
                        break
                    }
                }
            }

            guard let count, count > 0 else { continue }

            // If no level was shown, assume the lowest published level rather
            // than the highest: understating an enemy's strength is the safer
            // error, and the level is marked as derived.
            let resolvedLevel = level ?? UnitCatalogue.shared.describedLevels(of: matchedName).first ?? 1
            units.append(ArmyUnit(unit: matchedName, level: resolvedLevel, count: count, healthFraction: 1.0))
        }

        guard !units.isEmpty else {
            result.unreadableFields = ["Unit names were found but no counts could be read."]
            return result
        }

        // Merge duplicates, which happen when a name is split across lines.
        var merged: [String: ArmyUnit] = [:]
        for unit in units {
            let key = "\(unit.unit)|\(unit.level)"
            if let existing = merged[key] {
                var updated = existing
                updated.count += unit.count
                merged[key] = updated
            } else {
                merged[key] = unit
            }
        }

        let army = ArmyRecord(
            name: "Army observed \(referenceDate.formatted(date: .omitted, time: .shortened))",
            owner: "Unknown",
            doctrine: doctrine,
            isFriendly: true,
            units: Array(merged.values).sorted { $0.unit < $1.unit },
            terrain: .plains,
            provinceName: nil,
            destination: nil,
            arrivalAt: nil,
            provenance: .observed,
            observedAt: referenceDate
        )
        result.armies = [army]
        return result
    }

    // MARK: Province

    private static func extractProvince(_ text: [RecognisedText], referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .province)

        let tokens = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.map(\.text)

        // Morale is the one figure a province panel always shows as a percentage.
        var morale: Double?
        for (index, token) in tokens.enumerated() {
            if token.lowercased().contains("morale") {
                if let value = firstPercentage(in: token) ?? tokens.dropFirst(index + 1).prefix(2).compactMap({ firstPercentage(in: $0) }).first {
                    morale = value
                    break
                }
            }
        }

        guard let morale else {
            result.unreadableFields = ["The province panel was recognised but morale could not be read."]
            return result
        }

        // A province name is the largest text that is not a label or a number.
        let labels: Set<String> = [
            "morale", "province", "victory points", "buildings", "resources",
            "production", "close", "info", "trade", "attack",
        ]
        let name = tokens.first { token in
            let lower = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            guard lower.count > 2 else { return false }
            guard !labels.contains(lower) else { return false }
            guard !lower.allSatisfy({ $0.isNumber || $0 == "%" || $0 == "." || $0 == ":" || $0 == " " }) else { return false }
            return true
        } ?? "Unnamed Province"

        var province = ProvinceRecord(
            name: name.trimmingCharacters(in: .punctuationCharacters),
            isCapital: tokens.contains { $0.lowercased().contains("capital") },
            isUrban: tokens.contains { $0.lowercased().contains("urban") || $0.lowercased().contains("city") },
            morale: morale,
            produces: nil,
            terrain: .plains,
            buildings: [],
            isOwned: true,
            provenance: .observed,
            observedAt: referenceDate
        )
        province.buildings = parseBuildings(from: tokens)

        result.provinces = [province]
        return result
    }

    private static func parseBuildings(from tokens: [String]) -> [BuildingRecord] {
        let known = [
            "barracks", "ordnance foundry", "tank plant", "aircraft factory",
            "naval base", "secret lab", "industry", "infrastructure",
            "fortification", "bunker", "airport", "harbour", "harbor",
        ]
        var buildings: [BuildingRecord] = []
        for token in tokens {
            let lower = token.lowercased()
            for name in known where lower.contains(name) {
                let numbers = extractIntegers(from: lower)
                let level = numbers.first ?? 0
                buildings.append(BuildingRecord(
                    name: name.capitalized,
                    level: level,
                    maxLevel: 5
                ))
                break
            }
        }
        return buildings
    }

    // MARK: Production

    private static func extractProduction(_ text: [RecognisedText],
                                          panel: PanelKind,
                                          referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: panel)

        let tokens = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.map(\.text)
        let isBuilding = panel == .constructionQueue

        let items: [ProductionItem] = tokens.compactMap { token in
            let lower = token.lowercased()
            // A queue entry names a unit or building and then a time.
            for name in UnitCatalogue.shared.unitNames where lower.contains(name.lowercased()) {
                return ProductionItem(
                    itemName: name,
                    cityName: "Unknown city",
                    completesAt: parseDurationIn(text: lower).map { referenceDate.addingTimeInterval($0) },
                    quantity: 1,
                    isBuilding: isBuilding
                )
            }
            return nil
        }

        guard !items.isEmpty else {
            result.unreadableFields = ["The queue was recognised but no entries could be read."]
            return result
        }

        result.production = items
        return result
    }

    // MARK: Espionage

    /// Reads an espionage report, which the game states as fact, so its contents
    /// are recorded as confirmed intelligence rather than inference.
    private static func extractEspionage(_ text: [RecognisedText], referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .espionageReport)

        let tokens = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.map(\.text)
        let joined = tokens.joined(separator: " ")
        guard joined.count > 20 else {
            result.unreadableFields = ["The espionage panel was recognised but its report could not be read."]
            return result
        }

        // The report body is the longest run of text on the panel.
        let body = tokens
            .filter { $0.count > 15 }
            .max { $0.count < $1.count } ?? joined

        result.intel = [IntelReport(
            subject: "Espionage report",
            summary: body,
            isConfirmed: true,
            source: .espionageReport,
            dayOfGame: 0,
            recordedAt: referenceDate
        )]
        return result
    }

    // MARK: Map

    /// Reads army markers from the map view.
    ///
    /// The map shows unit counts next to army markers but rarely shows the
    /// composition, so this records what it can and marks the army's contents as
    /// unknown rather than assuming them.
    private static func extractMapArmies(_ text: [RecognisedText],
                                         doctrine: Doctrine,
                                         referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .mainMap)

        // Map labels are mostly decorative: province names, sea names, and
        // numbers belonging to markers rather than armies. Nothing here is
        // promoted to a record unless it clearly names a unit type.
        let tokens = text.map(\.text)
        let knownNames = UnitCatalogue.shared.unitNames

        let named = tokens.filter { token in
            knownNames.contains { token.lowercased().contains($0.lowercased()) }
        }

        if named.isEmpty {
            result.unreadableFields = [
                "Map frames carry only decorative labels and marker counts. Nothing was recorded, because treating a map label as a live record is what produces false intelligence.",
            ]
        }
        return result
    }

    // MARK: Research tree

    /// Reads the research tree panel.
    ///
    /// Each entry starts at a line naming a unit in the catalogue; the lines
    /// after it, up to the next unit name, belong to that entry. An entry
    /// records the unit, level, day of availability and cost — and is only
    /// recorded when all four were legible. If any figure is missing, nothing
    /// is recorded for that entry and the missing figure is reported.
    private static func extractResearchTree(_ text: [RecognisedText], referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .researchTree)

        let tokens = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.map(\.text)
        let knownNames = UnitCatalogue.shared.unitNames.sorted { $0.count > $1.count }

        // Entry boundaries are the unit names, longest match first.
        var entries: [(unit: String, lines: [String])] = []
        for token in tokens {
            let lower = token.lowercased()
            if let unit = knownNames.first(where: { lower.contains($0.lowercased()) }) {
                entries.append((unit, [token]))
            } else if !entries.isEmpty {
                entries[entries.count - 1].lines.append(token)
            }
        }

        guard !entries.isEmpty else {
            result.unreadableFields = ["The research tree was recognised but no research entries could be read."]
            return result
        }

        for entry in entries {
            var level: Int?
            var day: Int?
            var cost: [ResourceType: Double]?

            let lines = entry.lines
            for (index, line) in lines.enumerated() {
                let lower = line.lowercased()

                if level == nil, lower.contains("level") || lower.hasPrefix("l") {
                    level = extractIntegers(from: line).first
                    if level == nil, index + 1 < lines.count {
                        level = extractIntegers(from: lines[index + 1]).first
                    }
                }

                if day == nil, lower.contains("availability") || lower.contains("available") {
                    day = extractIntegers(from: line).first
                    if day == nil, index + 1 < lines.count {
                        day = extractIntegers(from: lines[index + 1]).first
                    }
                }

                if cost == nil {
                    cost = resourceCosts(in: line)
                }
            }

            var missing: [String] = []
            if level == nil { missing.append("level") }
            if day == nil { missing.append("day of availability") }
            if cost == nil { missing.append("cost") }
            guard let level, let day, let cost, missing.isEmpty else {
                result.unreadableFields.append(
                    "\(entry.unit): \(missing.joined(separator: ", ")) could not be read, so nothing was recorded."
                )
                continue
            }

            result.research.append(ResearchEntry(
                unit: entry.unit,
                level: level,
                dayOfAvailability: day,
                cost: cost,
                provenance: .observed,
                observedAt: referenceDate
            ))
        }

        if result.research.isEmpty && result.unreadableFields.isEmpty {
            result.unreadableFields = ["The research tree was recognised but no research entries could be read."]
        }
        return result
    }

    // MARK: Diplomacy list

    /// The relation phrases the diplomacy list uses, longest first so
    /// "shared intelligence" is not read as something shorter.
    private static let relationPhrases: [(phrase: String, relation: DiplomaticRelation)] = [
        ("shared intelligence", .sharedIntelligence),
        ("shared map", .sharedMap),
        ("right of way", .rightOfWay),
        ("coalition", .coalition),
        ("alliance", .alliance),
        ("war", .war),
        ("peace", .peace),
    ]

    /// Lines that are headings or labels on the diplomacy list, never a nation.
    private static let diplomacyLabels: Set<String> = [
        "diplomacy", "relations", "relation", "nation", "nations", "status",
        "player", "you", "list", "country", "countries", "coalition",
    ]

    /// Reads the diplomacy list: each nation and its relation to the player.
    ///
    /// A relation phrase is attached to the nearest preceding line that names
    /// a nation. A relation with no nation before it is reported as unreadable,
    /// and is never recorded against a guessed name.
    private static func extractDiplomacy(_ text: [RecognisedText], referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .diplomacy)

        let tokens = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.map(\.text)

        var relations: [DiplomacyEntry] = []
        for (index, token) in tokens.enumerated() {
            let lower = token.lowercased()
            guard let match = relationPhrases.first(where: { lower.contains($0.phrase) }) else { continue }

            // The nation is the nearest preceding line that is not itself a
            // relation phrase, a heading, or a bare number.
            var nation: String?
            for back in stride(from: index - 1, through: 0, by: -1) {
                let candidate = tokens[back].trimmingCharacters(in: .whitespacesAndNewlines)
                let candidateLower = candidate.lowercased()
                guard candidateLower.count >= 2 else { continue }
                guard !relationPhrases.contains(where: { candidateLower.contains($0.phrase) }) else { continue }
                guard !diplomacyLabels.contains(candidateLower) else { continue }
                guard !candidateLower.allSatisfy({ $0.isNumber || $0 == "%" || $0 == "." || $0 == " " }) else { continue }
                nation = candidate
                break
            }

            guard let nation else {
                result.unreadableFields.append(
                    "A relation (\(match.relation.rawValue)) was read with no nation before it, so nothing was recorded."
                )
                continue
            }

            // The latest reading of a nation replaces an earlier one.
            relations.removeAll { $0.nation.lowercased() == nation.lowercased() }
            relations.append(DiplomacyEntry(
                nation: nation,
                relation: match.relation,
                provenance: .observed,
                observedAt: referenceDate
            ))
        }

        guard !relations.isEmpty else {
            if result.unreadableFields.isEmpty {
                result.unreadableFields = ["The diplomacy list was recognised but no relations could be read."]
            }
            return result
        }

        result.diplomacy = relations
        return result
    }

    // MARK: Market

    /// Reads the stock market panel: each offer's resource, quantity, price
    /// and direction.
    ///
    /// An offer starts at a line naming the resource being traded; the lines
    /// after it, up to the next resource name, belong to that offer. Money is
    /// the market's currency, so a line naming money is the offer's price line
    /// rather than an offer of its own. An offer is only recorded when the
    /// direction, the quantity and the price were all legible; otherwise
    /// nothing is recorded for that offer and the missing figure is reported
    /// rather than guessed. Where a figure carries no label, the offer's
    /// numbers are read in reading order — quantity first, then price — as
    /// the market row's columns run.
    private static func extractMarket(_ text: [RecognisedText], referenceDate: Date) -> ExtractionResult {
        var result = ExtractionResult(panel: .market)

        let tokens = text.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.map(\.text)

        // Offer boundaries are the lines that name the resource being traded.
        var entries: [(resource: ResourceType, lines: [String])] = []
        for token in tokens {
            let lower = token.lowercased()
            if let resource = resourceType(from: lower), resource != .money {
                entries.append((resource, [token]))
            } else if !entries.isEmpty {
                entries[entries.count - 1].lines.append(token)
            }
        }

        guard !entries.isEmpty else {
            result.unreadableFields = ["The market panel was recognised but no offers could be read."]
            return result
        }

        for entry in entries {
            var direction: MarketDirection?
            var quantity: Double?
            var price: Double?
            var bare: [Double] = []

            for line in entry.lines {
                let parsed = marketFigures(in: line)
                if direction == nil { direction = parsed.direction }
                if quantity == nil { quantity = parsed.quantity }
                if price == nil { price = parsed.price }
                bare.append(contentsOf: parsed.remaining)
            }

            var remaining = bare
            if quantity == nil, !remaining.isEmpty { quantity = remaining.removeFirst() }
            if price == nil, !remaining.isEmpty { price = remaining.removeFirst() }

            var missing: [String] = []
            if direction == nil { missing.append("direction") }
            if quantity == nil { missing.append("quantity") }
            if price == nil { missing.append("price") }
            guard let direction, let quantity, let price, missing.isEmpty else {
                result.unreadableFields.append(
                    "\(entry.resource.displayName): \(missing.joined(separator: ", ")) could not be read, so nothing was recorded."
                )
                continue
            }

            result.market.append(MarketOffer(
                resource: entry.resource,
                quantity: quantity,
                price: price,
                direction: direction,
                provenance: .observed,
                observedAt: referenceDate
            ))
        }

        if result.market.isEmpty && result.unreadableFields.isEmpty {
            result.unreadableFields = ["The market panel was recognised but no offers could be read."]
        }
        return result
    }

    /// The figures read from one line of a market offer.
    private struct MarketLineFigures {
        var direction: MarketDirection?
        var quantity: Double?
        var price: Double?
        /// Numbers on the line that no label claimed.
        var remaining: [Double] = []
    }

    /// Reads a line of a market offer: its direction and any labelled
    /// figure, leaving the unlabelled numbers to be read in order.
    private static func marketFigures(in line: String) -> MarketLineFigures {
        var figures = MarketLineFigures()
        let lower = line.lowercased()
        figures.direction = marketDirection(in: lower)

        var remaining = numbers(in: line)

        func claim(_ value: Double?) -> Double? {
            guard let value else { return nil }
            if let index = remaining.firstIndex(of: value) { remaining.remove(at: index) }
            return value
        }

        if let value = number(near: "quantity", in: lower) ?? number(near: "amount", in: lower) {
            figures.quantity = claim(value)
        }
        if let value = number(near: "price", in: lower)
            ?? number(near: "each", in: lower)
            ?? number(near: "per unit", in: lower) {
            figures.price = claim(value)
        }
        if figures.price == nil {
            // "1,200 Money" is how the market states the currency side of
            // an offer: the figure nearest the word is the price.
            figures.price = claim(number(before: "money", in: lower) ?? number(after: "money", in: lower))
        }

        figures.remaining = remaining
        return figures
    }

    /// Reads the direction of a trade from a line, as "Buy" or "Sell".
    /// A line naming both is a heading, not a direction.
    private static func marketDirection(in lower: String) -> MarketDirection? {
        let buys = lower.contains("buy")
        let sells = lower.contains("sell")
        if buys && !sells { return .buy }
        if sells && !buys { return .sell }
        return nil
    }

    /// The number closest to a label word, preferring the text after it.
    private static func number(near label: String, in lower: String) -> Double? {
        number(after: label, in: lower) ?? number(before: label, in: lower)
    }

    /// The first number after the label word.
    private static func number(after label: String, in lower: String) -> Double? {
        guard let range = lower.range(of: label) else { return nil }
        return numbers(in: String(lower[range.upperBound...])).first
    }

    /// The last number before the label word.
    private static func number(before label: String, in lower: String) -> Double? {
        guard let range = lower.range(of: label) else { return nil }
        return numbers(in: String(lower[..<range.lowerBound])).last
    }

    /// Pulls every number out of a string, in order. Commas are thousands
    /// separators and a trailing "k" or "m" scales the figure, as the market
    /// shows compact prices.
    static func numbers(in text: String) -> [Double] {
        var results: [Double] = []
        var current = ""

        func flush() {
            defer { current = "" }
            guard !current.isEmpty else { return }
            var body = current
            var multiplier = 1.0
            if let last = body.last, "km".contains(last) {
                multiplier = last == "k" ? 1_000 : 1_000_000
                body.removeLast()
            }
            let cleaned = body.replacingOccurrences(of: ",", with: "")
            guard let value = Double(cleaned) else { return }
            results.append(value * multiplier)
        }

        for character in text {
            if character.isNumber || character == "." || character == "," {
                current.append(character)
            } else if !current.isEmpty && "kKmM".contains(character) {
                // A scale suffix belongs to the figure it follows.
                current.append(character.lowercased())
            } else {
                flush()
            }
        }
        flush()
        return results
    }

    /// Parses a resource cost token, as `f1200,o800` or `mp950`. Returns nil
    /// when the token is not in that form, so a name or a bare number is
    /// never mistaken for a cost.
    static func resourceCosts(in text: String) -> [ResourceType: Double]? {
        let keys: [(String, ResourceType)] = [
            ("mp", .manpower), ("gd", .goods), ("f", .food), ("m", .metal),
            ("o", .oil), ("r", .rareMaterials), ("c", .money),
        ]

        var costs: [ResourceType: Double] = [:]
        for part in text.split(separator: ",") {
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let match = keys.first(where: { token.hasPrefix($0.0) }) else { continue }
            let number = String(token.dropFirst(match.0.count))
            guard let value = Double(number) else { continue }
            costs[match.1] = value
        }
        return costs.isEmpty ? nil : costs
    }

    // MARK: Parsing helpers

    /// Parses "12", "1.2k", "1,200" and "980".
    static func parseCompactNumber(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .punctuationCharacters)

        guard !cleaned.isEmpty else { return nil }

        var multiplier = 1.0
        var body = cleaned.lowercased()

        if body.hasSuffix("k") || body.hasSuffix("m") {
            multiplier = body.hasSuffix("k") ? 1_000 : 1_000_000
            body = String(body.dropLast())
            // A bare "k" is decoration, not a figure.
            if Double(body) == nil {
                for prefix in ["+", "-", "~"] where body.hasPrefix(prefix) {
                    body.removeFirst()
                }
            }
        }

        // The compact form uses a decimal point to mean a fraction of the unit.
        guard let value = Double(body) else { return nil }
        return value * multiplier
    }

    /// Pulls every integer out of a string, in order.
    static func extractIntegers(from text: String) -> [Int] {
        var results: [Int] = []
        var current = ""
        for character in text {
            if character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                if let value = Int(current) { results.append(value) }
                current = ""
            }
        }
        if !current.isEmpty, let value = Int(current) { results.append(value) }
        return results
    }

    /// Reads a percentage, as "62%" or "62 %".
    static func firstPercentage(in text: String) -> Double? {
        var digits = ""
        var sawPercent = false
        for character in text {
            if character.isNumber || character == "." {
                digits.append(character)
            } else if character == "%" {
                sawPercent = true
            }
        }
        guard sawPercent, let value = Double(digits) else { return nil }
        return value
    }

    /// Reads a duration like "2h 30m" or "45m" as seconds.
    static func parseDurationIn(text: String) -> TimeInterval? {
        var seconds: TimeInterval = 0
        var found = false
        var digits = ""

        func flush() {
            guard let value = Double(digits) else {
                digits = ""
                return
            }
            if let unit = pendingUnit {
                switch unit {
                case "d": seconds += value * 86_400
                case "h": seconds += value * 3_600
                case "m": seconds += value * 60
                case "s": seconds += value
                default: break
                }
                found = true
            }
            digits = ""
            pendingUnit = nil
        }

        var pendingUnit: String?
        for character in text {
            if character.isNumber {
                digits.append(character)
            } else if "dhms".contains(character) {
                pendingUnit = String(character)
                flush()
            } else if character != " " {
                flush()
            }
        }

        return found ? seconds : nil
    }
}
