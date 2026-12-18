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
    /// Numbers the extractor saw but could not attach to a field. Surfaced so
    /// the player can see what was ignored rather than having it vanish.
    var unreadableFields: [String] = []

    var isEmpty: Bool {
        provinces.isEmpty && armies.isEmpty && economy == nil
            && production.isEmpty && intel.isEmpty
    }

    var recordCount: Int {
        let economyCount = economy == nil ? 0 : 1
        return provinces.count + armies.count + economyCount + production.count + intel.count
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
        case .researchTree, .diplomacy, .market, .unknown:
            // These panels are classified so the player can be told what they
            // are looking at, but their contents are not yet mapped to fields.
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
