import Foundation

/// Decodes one line of the bundled catalogue.
///
/// The format is a tilde-separated record, chosen because it is compact enough
/// to sit in the app bundle and simple enough to verify by eye:
///
///     name~level~category~armorClass~mode~hitpoints~averageDamage~buildSeconds~
///     costs~properties~combat~terrain
///
/// `costs` is `keyValue` pairs (`f1100,mp950`); `combat` is eighteen
/// pipe-separated numbers, attack then defence for each armour class in
/// `ArmorClass.allCases` order, with `x` meaning "cannot be defended against";
/// `terrain` is `index:fieldValue` groups where fields are h(health),
/// a(attack), s(speed) and g(strength).
enum UnitRecordCoder {

    private static let costKeys: [String: ResourceType] = [
        "f": .food, "gd": .goods, "m": .metal, "o": .oil,
        "r": .rareMaterials, "mp": .manpower, "c": .money,
    ]

    private static let terrainOrder: [Terrain] = [
        .plains, .hills, .mountains, .forest, .urban, .sea, .enemyTerritory,
    ]

    static func decode(_ line: String) throws -> UnitRecord? {
        let fields = line.components(separatedBy: "~")
        guard fields.count >= 12 else {
            throw CatalogueError.malformedLine(line)
        }

        let name = fields[0]
        guard let level = Int(fields[1]),
              let category = UnitCategory(rawValue: fields[2]),
              let armorClass = ArmorClass(rawValue: fields[3]) else {
            throw CatalogueError.malformedLine(line)
        }

        let mode = fields[4].isEmpty ? nil : fields[4]
        let hitpoints = Double(fields[5]) ?? 0
        let averageDamage = Double(fields[6]) ?? 0
        let buildSeconds = Double(fields[7]) ?? 0

        var costs: [ResourceType: Double] = [:]
        for pair in fields[8].split(separator: ",") {
            // Longest key first so `mp` is not read as `m`.
            for key in ["mp", "gd", "f", "m", "o", "r", "c"] where pair.hasPrefix(key) {
                if let resource = costKeys[key],
                   let value = Double(pair.dropFirst(key.count)) {
                    costs[resource] = value
                }
                break
            }
        }

        let properties = fields[9].isEmpty ? [] : fields[9].components(separatedBy: "|")

        let combatNumbers = fields[10].components(separatedBy: "|")
        var combatValues: [ArmorClass: DamageProfile] = [:]
        for (index, armor) in ArmorClass.allCases.enumerated() {
            let attackIndex = index * 2
            let defenseIndex = attackIndex + 1
            guard attackIndex < combatNumbers.count else { break }
            let attack = Double(combatNumbers[attackIndex]) ?? 0
            var defense: Double?
            if defenseIndex < combatNumbers.count {
                let token = combatNumbers[defenseIndex]
                // `x` marks a class that cannot be defended against.
                defense = token == "x" ? nil : Double(token)
            } else {
                defense = nil
            }
            combatValues[armor] = DamageProfile(attack: attack, defense: defense)
        }

        var terrain: [Terrain: TerrainEffect] = [:]
        for group in fields[11].split(separator: "|") {
            let parts = group.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let index = Int(parts[0]),
                  index < terrainOrder.count else { continue }
            var effect = TerrainEffect(health: nil, attackModifier: nil, speedModifier: nil, strengthModifier: nil)
            for token in parts[1].split(separator: ",") {
                guard let field = token.first, let value = Double(token.dropFirst()) else { continue }
                switch field {
                case "h": effect.health = value
                case "a": effect.attackModifier = value
                case "s": effect.speedModifier = value
                case "g": effect.strengthModifier = value
                default: break
                }
            }
            terrain[terrainOrder[index]] = effect
        }

        return UnitRecord(
            genericName: name,
            unitName: name,
            level: level,
            doctrine: .allies,
            category: category,
            armorClass: armorClass,
            hitpoints: hitpoints,
            averageDamage: averageDamage,
            production: ProductionInfo(costs: costs, minTimeInSeconds: buildSeconds),
            specialProperties: properties,
            combat: CombatStatistics(values: combatValues),
            terrain: terrain,
            mode: mode,
            provenance: .observed
        )
    }
}
