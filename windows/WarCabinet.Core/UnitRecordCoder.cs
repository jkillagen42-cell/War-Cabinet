using System.Globalization;

namespace WarCabinet.Core;

/// <summary>
/// Decodes one line of the bundled catalogue.
/// </summary>
/// <remarks>
/// The format is a tilde-separated record, chosen because it is compact enough
/// to sit in the app bundle and simple enough to verify by eye:
/// <code>
/// name~level~category~armorClass~mode~hitpoints~averageDamage~buildSeconds~
/// costs~properties~combat~terrain
/// </code>
/// Costs are key/value pairs (f1100,mp950); combat is eighteen pipe-separated
/// numbers, attack then defence for each armour class in declaration order,
/// with x meaning "cannot be defended against"; terrain is index:fieldValue
/// groups where fields are h(health), a(attack), s(speed) and g(strength).
///
/// This decoder is a line-for-line port of UnitRecordCoder.swift. Any change
/// here must be made there too, or the two platforms will read the same file
/// differently.
/// </remarks>
public static class UnitRecordCoder
{
    private static readonly Dictionary<string, ResourceType> CostKeys = new(StringComparer.Ordinal)
    {
        ["f"] = ResourceType.Food,
        ["gd"] = ResourceType.Goods,
        ["m"] = ResourceType.Metal,
        ["o"] = ResourceType.Oil,
        ["r"] = ResourceType.RareMaterials,
        ["mp"] = ResourceType.Manpower,
        ["c"] = ResourceType.Money,
    };

    /// <summary>Longest first so "mp" is not read as "m".</summary>
    private static readonly string[] CostKeyOrder = ["mp", "gd", "f", "m", "o", "r", "c"];

    public static UnitRecord? Decode(string line)
    {
        var fields = line.Split('~');
        if (fields.Length < 12)
            throw new CatalogueException($"Malformed catalogue line: {Truncate(line)}");

        var name = fields[0];
        if (!int.TryParse(fields[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out var level))
            throw new CatalogueException($"Malformed catalogue line: {Truncate(line)}");

        UnitCategory category;
        ArmorClass armorClass;
        try
        {
            category = UnitCategoryInfo.ParseCategory(fields[2]);
            armorClass = ArmorClassInfo.ParseArmor(fields[3]);
        }
        catch (FormatException)
        {
            throw new CatalogueException($"Malformed catalogue line: {Truncate(line)}");
        }

        var mode = fields[4].Length == 0 ? null : fields[4];
        var hitpoints = ParseDouble(fields[5]);
        var averageDamage = ParseDouble(fields[6]);
        var buildSeconds = ParseDouble(fields[7]);

        var costs = new Dictionary<ResourceType, double>();
        foreach (var pair in fields[8].Split(',', StringSplitOptions.RemoveEmptyEntries))
        {
            foreach (var key in CostKeyOrder)
            {
                if (!pair.StartsWith(key, StringComparison.Ordinal)) continue;
                if (CostKeys.TryGetValue(key, out var resource))
                {
                    var raw = pair[key.Length..];
                    if (raw.Length > 0 && double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out var value))
                        costs[resource] = value;
                }
                break;
            }
        }

        var properties = fields[9].Length == 0
            ? (IReadOnlyList<string>)[]
            : fields[9].Split('|');

        var combatNumbers = fields[10].Split('|');
        var combatValues = new DamageProfile[ArmorClassInfo.All.Length];
        for (var index = 0; index < ArmorClassInfo.All.Length; index++)
        {
            var attackIndex = index * 2;
            var defenseIndex = attackIndex + 1;
            if (attackIndex >= combatNumbers.Length)
            {
                combatValues[index] = new DamageProfile(0, null);
                continue;
            }
            var attack = ParseDouble(combatNumbers[attackIndex]);
            double? defense = null;
            if (defenseIndex < combatNumbers.Length)
            {
                var token = combatNumbers[defenseIndex];
                // "x" marks a class that cannot be defended against.
                defense = token == "x" ? null : ParseDouble(token);
            }
            combatValues[index] = new DamageProfile(attack, defense);
        }

        var terrain = new Dictionary<Terrain, TerrainEffect>();
        foreach (var group in fields[11].Split('|', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = group.Split(':', 2);
            if (parts.Length != 2) continue;
            if (!int.TryParse(parts[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out var terrainIndex))
                continue;
            if (terrainIndex < 0 || terrainIndex >= TerrainInfo.All.Length) continue;

            var effect = TerrainEffect.None;
            foreach (var token in parts[1].Split(',', StringSplitOptions.RemoveEmptyEntries))
            {
                if (token.Length == 0) continue;
                var field = token[0];
                if (!double.TryParse(token[1..], NumberStyles.Float, CultureInfo.InvariantCulture, out var value))
                    continue;
                effect = field switch
                {
                    'h' => effect with { Health = value },
                    'a' => effect with { AttackModifier = value },
                    's' => effect with { SpeedModifier = value },
                    'g' => effect with { StrengthModifier = value },
                    _ => effect,
                };
            }
            terrain[TerrainInfo.All[terrainIndex]] = effect;
        }

        return new UnitRecord
        {
            GenericName = name,
            UnitName = name,
            Level = level,
            Doctrine = Doctrine.Allies,
            Category = category,
            ArmorClass = armorClass,
            Hitpoints = hitpoints,
            AverageDamage = averageDamage,
            Production = new ProductionInfo { Costs = costs, MinTimeInSeconds = buildSeconds },
            SpecialProperties = properties,
            Combat = new CombatStatistics(combatValues),
            Terrain = terrain,
            Mode = mode,
            Provenance = Provenance.Observed,
        };
    }

    private static double ParseDouble(string text) =>
        double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var value) ? value : 0;

    private static string Truncate(string line) =>
        line.Length <= 60 ? line : line[..60];
}

/// <summary>
/// The doctrine percentage table, transcribed from wiki.callofwar.com/wiki/DOCTRINES
/// and mirrored by cow-calc's synthesiser (MIT).
/// </summary>
/// <remarks>
/// The wiki states that a doctrine's general values apply to all of its units
/// and that a unit's own values are added to them before the total is applied.
/// This table must stay identical to CatalogueLoader.swift's built-in copy.
/// </remarks>
public static class DoctrineModifierTable
{
    public static Dictionary<Doctrine, DoctrineModifiers> BuiltIn()
    {
        static ModifierSet S(
            double damageAll = 0,
            double hitpoints = 0,
            double cost = 0,
            double time = 0,
            Dictionary<ArmorClass, double>? damage = null,
            Dictionary<Terrain, double>? terrain = null) =>
            new()
            {
                DamageAll = damageAll,
                Hitpoints = hitpoints,
                ProductionCost = cost,
                ProductionTime = time,
                TerrainAll = 0,
                DamageByClass = damage ?? [],
                TerrainByType = terrain ?? [],
            };

        var allies = new DoctrineModifiers
        {
            Overall = S(0, 0, 0, -30),
            PerUnit = new Dictionary<string, ModifierSet>(StringComparer.Ordinal)
            {
                ["Mechanized Infantry"] = S(0, 10, -10),
                ["Commandos"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Unarmored] = 15 }),
                ["Paratroopers"] = S(0, 10, -15),
                ["SP Artillery"] = S(0, 10, 0, 0, damage: new() { [ArmorClass.HeavyArmor] = 15 }),
                ["Tank Destroyer"] = S(0, 0, -15),
                ["Tactical Bomber"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.LightArmor] = 15 }),
                ["Strategic Bomber"] = S(0, 15),
                ["Destroyer"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Submarine] = 15 }),
                ["Nuclear Bomber"] = S(0, 15),
            },
        };

        var axis = new DoctrineModifiers
        {
            Overall = S(15, 15, 10),
            PerUnit = new Dictionary<string, ModifierSet>(StringComparer.Ordinal)
            {
                ["Motorized Infantry"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Unarmored] = 15 }),
                ["Anti Air"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.HeavyArmor] = 15, [ArmorClass.Airplane] = 15 }),
                ["Medium Tank"] = S(0, 10),
                ["Heavy Tank"] = S(10),
                ["Attack Bomber"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Unarmored] = 15, [ArmorClass.HeavyArmor] = 15 }),
                ["Submarine"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Ship] = 15 }),
                ["Rocket"] = S(15),
                ["Rocket Fighter"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Airplane] = 15 }),
            },
        };

        var comintern = new DoctrineModifiers
        {
            Overall = S(-10, 0, -15),
            PerUnit = new Dictionary<string, ModifierSet>(StringComparer.Ordinal)
            {
                ["Militia"] = S(0, 0, 0, 0, terrain: new() { [Terrain.Mountains] = 50, [Terrain.Urban] = 25 }),
                ["Infantry"] = S(0, 0, 0, -30),
                ["Artillery"] = S(0, 0, -10, -20),
                ["Anti Tank"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.LightArmor] = 15, [ArmorClass.HeavyArmor] = 15 }),
                ["Medium Tank"] = S(10, 0, 0, -20),
                ["Heavy Tank"] = S(0, 10, 0, 0, damage: new() { [ArmorClass.HeavyArmor] = 15 }),
                ["Attack Bomber"] = S(0, 15, 0, -15),
                ["Cruiser"] = S(0, 15),
                ["Rocket Artillery"] = S(0, 0, 0, -20),
                ["SP Rocket Artillery"] = S(10),
            },
        };

        var panAsianOverall = S(0, -10);
        panAsianOverall.TerrainAll = 20;

        var panAsian = new DoctrineModifiers
        {
            Overall = panAsianOverall,
            PerUnit = new Dictionary<string, ModifierSet>(StringComparer.Ordinal)
            {
                ["Infantry"] = S(0, 10, 0, 0, terrain: new() { [Terrain.Forest] = 30 }),
                ["Artillery"] = S(0, 0, -10, 0, damage: new() { [ArmorClass.Unarmored] = 15 }),
                ["Armored Car"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Unarmored] = 20 }),
                ["Light Tank"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Unarmored] = 15, [ArmorClass.LightArmor] = 15 }),
                ["Interceptor"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Airplane] = 15 }),
                ["Naval Bomber"] = S(0, 0, 0, 0, damage: new() { [ArmorClass.Ship] = 15, [ArmorClass.Submarine] = 15 }),
                ["Battleship"] = S(10, 10),
                ["Aircraft Carrier"] = S(0, 0, 0, -20),
                ["Flying Bomb"] = S(20, 0, 0, -30),
            },
        };

        return new Dictionary<Doctrine, DoctrineModifiers>
        {
            [Doctrine.Allies] = allies,
            [Doctrine.Axis] = axis,
            [Doctrine.Comintern] = comintern,
            [Doctrine.PanAsian] = panAsian,
        };
    }
}
