import Foundation

/// Loads the bundled unit catalogue and resolves any (unit, level, doctrine)
/// combination, applying doctrine modifiers where the catalogue holds no direct
/// record.
///
/// The catalogue holds only the Allies figures, because those are the ones
/// published in full. The other three doctrines are produced by applying the
/// wiki's doctrine percentages to the Allies base, exactly as the wiki says the
/// game does: general modifiers plus unit-specific ones, summed before use.
/// Anything resolved that way is returned as `.estimated`, never `.observed`.
final class UnitCatalogue {

    static let shared = UnitCatalogue()

    private(set) var records: [UnitRecord] = []
    private(set) var doctrineModifiers: [Doctrine: DoctrineModifiers] = [:]
    private(set) var loadError: String?

    /// Every generic unit name, sorted.
    private(set) var unitNames: [String] = []

    /// The levels that actually exist per unit. Elite levels are booster-locked
    /// and largely absent from published tables, so this is not always 1...7 and
    /// must never be assumed to be.
    private(set) var levelsByUnit: [String: [Int]] = [:]

    private var byKey: [String: UnitRecord] = [:]
    private var baseByUnitLevel: [String: UnitRecord] = [:]

    init() {
        load()
    }

    // MARK: - Loading

    private func load() {
        guard let url = Bundle.main.url(forResource: "unit-catalogue", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            loadError = "unit-catalogue.txt is missing from the app bundle"
            return
        }
        do {
            try ingest(text)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Exposed so tests can load the same text without a bundle.
    func ingest(_ text: String) throws {
        var parsed: [UnitRecord] = []
        var namesSeen = Set<String>()

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let record = try UnitRecordCoder.decode(String(line)) else { continue }
            parsed.append(record)
            namesSeen.insert(record.genericName)
        }

        guard !parsed.isEmpty else { throw CatalogueError.empty }

        records = parsed
        unitNames = namesSeen.sorted()
        levelsByUnit = [:]
        byKey = [:]
        baseByUnitLevel = [:]

        for record in parsed {
            levelsByUnit[record.genericName, default: []].append(record.level)
            byKey[record.id] = record
            baseByUnitLevel["\(record.genericName)|\(record.level)|\(record.mode ?? "")"] = record
        }
        levelsByUnit = levelsByUnit.mapValues { $0.sorted() }
        doctrineModifiers = Self.builtInDoctrineModifiers
    }

    // MARK: - Resolution

    enum Lookup {
        case found(UnitRecord)
        /// This unit is not published at this level — elite levels are
        /// booster-locked and are absent from the shipped data.
        case levelNotPublished(unit: String, availableLevels: [Int])
        case unknownUnit(String)

        var record: UnitRecord? {
            if case .found(let record) = self { return record }
            return nil
        }
    }

    func highestLevel(of unit: String) -> Int? {
        levelsByUnit[unit]?.max()
    }

    func describedLevels(of unit: String) -> [Int] {
        levelsByUnit[unit] ?? []
    }

    /// Resolves a unit at a level for a doctrine. A missing level is reported as
    /// such — it is never substituted or interpolated.
    func resolve(unit: String, level: Int, doctrine: Doctrine, mode: String? = nil) -> Lookup {
        let modeKey = mode ?? ""

        if let direct = byKey["\(doctrine.rawValue)|\(unit)|\(level)|\(modeKey)"] {
            return .found(direct)
        }

        guard let base = baseByUnitLevel["\(unit)|\(level)|\(modeKey)"] else {
            guard levelsByUnit[unit] != nil else { return .unknownUnit(unit) }
            return .levelNotPublished(unit: unit, availableLevels: describedLevels(of: unit))
        }

        if doctrine == .allies {
            return .found(base)
        }

        guard let modifiers = doctrineModifiers[doctrine] else {
            return .found(base)
        }

        return .found(DoctrineResolver.apply(modifiers: modifiers, target: doctrine, unit: unit, to: base))
    }

    /// Every resolvable record for one unit name across all doctrines.
    func family(of unit: String) -> [UnitRecord] {
        Doctrine.allCases.flatMap { doctrine in
            describedLevels(of: unit).compactMap {
                resolve(unit: unit, level: $0, doctrine: doctrine).record
            }
        }
    }

    func records(in category: UnitCategory) -> [UnitRecord] {
        records.filter { $0.category == category }
    }

    /// The category a unit belongs to, for pointing the player at the right
    /// research tab. Nil when the unit is not in the catalogue at all.
    func categoryOf(_ unit: String) -> UnitCategory? {
        records.first { $0.genericName == unit }?.category
    }

    /// Every unit name in one category, sorted, for pickers.
    func unitNames(in category: UnitCategory) -> [String] {
        Array(Set(records.filter { $0.category == category }.map(\.genericName))).sorted()
    }

    // MARK: - Doctrine modifiers
    //
    // Transcribed from the doctrine percentage table published on the Call of War
    // wiki (wiki.callofwar.com/wiki/DOCTRINES) and mirrored by cow-calc's
    // synthesiser (MIT). The wiki states that a doctrine's general values apply
    // to all of its units and that a unit's own values are added to them before
    // the total is applied.

    private static let builtInDoctrineModifiers: [Doctrine: DoctrineModifiers] = {
        func s(_ damageAll: Double = 0,
               _ hitpoints: Double = 0,
               _ cost: Double = 0,
               _ time: Double = 0,
               damage: [ArmorClass: Double] = [:],
               terrain: [Terrain: Double] = [:]) -> ModifierSet {
            ModifierSet(
                damageAll: damageAll,
                damageByClass: damage,
                hitpoints: hitpoints,
                productionCost: cost,
                productionTime: time,
                terrainAll: 0,
                terrainByType: terrain
            )
        }

        let allies = DoctrineModifiers(
            overall: s(0, 0, 0, -30),
            perUnit: [
                "Mechanized Infantry": s(0, 10, -10),
                "Commandos": s(0, 0, 0, 0, damage: [.unarmored: 15]),
                "Paratroopers": s(0, 10, -15),
                "SP Artillery": s(0, 10, 0, 0, damage: [.heavyArmor: 15]),
                "Tank Destroyer": s(0, 0, -15),
                "Tactical Bomber": s(0, 0, 0, 0, damage: [.lightArmor: 15]),
                "Strategic Bomber": s(0, 15),
                "Destroyer": s(0, 0, 0, 0, damage: [.submarine: 15]),
                "Nuclear Bomber": s(0, 15),
            ]
        )

        let axis = DoctrineModifiers(
            overall: s(15, 15, 10),
            perUnit: [
                "Motorized Infantry": s(0, 0, 0, 0, damage: [.unarmored: 15]),
                "Anti Air": s(0, 0, 0, 0, damage: [.heavyArmor: 15, .airplane: 15]),
                "Medium Tank": s(0, 10),
                "Heavy Tank": s(10),
                "Attack Bomber": s(0, 0, 0, 0, damage: [.unarmored: 15, .heavyArmor: 15]),
                "Submarine": s(0, 0, 0, 0, damage: [.ship: 15]),
                "Rocket": s(15),
                "Rocket Fighter": s(0, 0, 0, 0, damage: [.airplane: 15]),
            ]
        )

        let comintern = DoctrineModifiers(
            overall: s(-10, 0, -15),
            perUnit: [
                "Militia": s(0, 0, 0, 0, terrain: [.mountains: 50, .urban: 25]),
                "Infantry": s(0, 0, 0, -30),
                "Artillery": s(0, 0, -10, -20),
                "Anti Tank": s(0, 0, 0, 0, damage: [.lightArmor: 15, .heavyArmor: 15]),
                "Medium Tank": s(10, 0, 0, -20),
                "Heavy Tank": s(0, 10, 0, 0, damage: [.heavyArmor: 15]),
                "Attack Bomber": s(0, 15, 0, -15),
                "Cruiser": s(0, 15),
                "Rocket Artillery": s(0, 0, 0, -20),
                "SP Rocket Artillery": s(10),
            ]
        )

        var panAsianOverall = s(0, -10)
        panAsianOverall.terrainAll = 20

        let panAsian = DoctrineModifiers(
            overall: panAsianOverall,
            perUnit: [
                "Infantry": s(0, 10, 0, 0, terrain: [.forest: 30]),
                "Artillery": s(0, 0, -10, 0, damage: [.unarmored: 15]),
                "Armored Car": s(0, 0, 0, 0, damage: [.unarmored: 20]),
                "Light Tank": s(0, 0, 0, 0, damage: [.unarmored: 15, .lightArmor: 15]),
                "Interceptor": s(0, 0, 0, 0, damage: [.airplane: 15]),
                "Naval Bomber": s(0, 0, 0, 0, damage: [.ship: 15, .submarine: 15]),
                "Battleship": s(10, 10),
                "Aircraft Carrier": s(0, 0, 0, -20),
                "Flying Bomb": s(20, 0, 0, -30),
            ]
        )

        return [.allies: allies, .axis: axis, .comintern: comintern, .panAsian: panAsian]
    }()
}

enum CatalogueError: LocalizedError {
    case empty
    case malformedLine(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "The unit catalogue contained no records."
        case .malformedLine(let line):
            return "Malformed catalogue line: \(line.prefix(60))"
        }
    }
}
