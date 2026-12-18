namespace WarCabinet.Core;

/// <summary>
/// One unit at one level for one doctrine, as it exists in the shipped
/// catalogue.
/// </summary>
/// <remarks>
/// Provenance is per-record rather than per-catalogue. The Allies figures are
/// transcribed from published stat tables and are Observed; the other three
/// doctrines are produced by applying the wiki's doctrine percentage table to
/// those figures and are therefore Estimated. Carrying the flag on the record
/// means the UI can never accidentally present an estimate as a fact.
/// </remarks>
public sealed class UnitRecord
{
    public required string GenericName { get; init; }
    public required string UnitName { get; init; }
    public required int Level { get; init; }
    public required Doctrine Doctrine { get; init; }
    public required UnitCategory Category { get; init; }
    public required ArmorClass ArmorClass { get; init; }
    public required double Hitpoints { get; set; }
    public required double AverageDamage { get; set; }
    public required ProductionInfo Production { get; init; }
    public required IReadOnlyList<string> SpecialProperties { get; init; }
    public required CombatStatistics Combat { get; set; }
    public required Dictionary<Terrain, TerrainEffect> Terrain { get; set; }
    public string? Mode { get; init; }
    public required Provenance Provenance { get; set; }

    /// <summary>The record's stable identity across the catalogue.</summary>
    public string Id => $"{Doctrine.ToWire()}|{GenericName}|{Level}|{Mode ?? string.Empty}";

    /// <summary>
    /// Whether this unit can be produced normally, or exists only as a booster
    /// card. Boosters cannot be researched, so advice about them is advice the
    /// player cannot act on.
    /// </summary>
    public bool IsBoosterOnly => SpecialProperties.Contains("Booster Only");

    public TerrainEffect TerrainEffect(Terrain terrain) =>
        Terrain.TryGetValue(terrain, out var effect)
            ? effect
            : new TerrainEffect(Hitpoints, null, null, null);
}

public sealed class ProductionInfo
{
    public required Dictionary<ResourceType, double> Costs { get; set; }
    public required double MinTimeInSeconds { get; set; }

    /// <summary>
    /// The game's upgrade rule: 50% of the production cost and 50% of the
    /// production time of the target level.
    /// </summary>
    public Dictionary<ResourceType, double> UpgradeCosts() =>
        Costs.ToDictionary(pair => pair.Key, pair => pair.Value * 0.5);

    public double UpgradeTimeInSeconds() => MinTimeInSeconds * 0.5;

    public double Cost(ResourceType resource) =>
        Costs.TryGetValue(resource, out var value) ? value : 0;
}

/// <summary>
/// One doctrine's percentage adjustments, transcribed from the wiki's doctrine
/// table. Values are percentages: 15 means +15%.
/// </summary>
public sealed class DoctrineModifiers
{
    /// <summary>Applied to every unit of the doctrine.</summary>
    public required ModifierSet Overall { get; init; }

    /// <summary>Applied in addition to Overall, keyed by generic unit name.</summary>
    public required Dictionary<string, ModifierSet> PerUnit { get; init; }
}

/// <summary>One doctrine's adjustments. All fields are percentages.</summary>
public sealed class ModifierSet
{
    /// <summary>Damage adjustment against every armour class.</summary>
    public double DamageAll { get; set; }

    /// <summary>Damage adjustment against specific classes, added to DamageAll.</summary>
    public Dictionary<ArmorClass, double> DamageByClass { get; set; } = [];

    public double Hitpoints { get; set; }
    public double ProductionCost { get; set; }
    public double ProductionTime { get; set; }

    /// <summary>Terrain strength adjustment applied to every terrain.</summary>
    public double TerrainAll { get; set; }

    /// <summary>Terrain strength adjustment for specific terrain.</summary>
    public Dictionary<Terrain, double> TerrainByType { get; set; } = [];

    public bool IsEmpty =>
        DamageAll == 0 && DamageByClass.Count == 0 && Hitpoints == 0
        && ProductionCost == 0 && ProductionTime == 0
        && TerrainAll == 0 && TerrainByType.Count == 0;

    /// <summary>
    /// The wiki's rule: a unit's own advantages are added to the doctrine's
    /// general ones before the total is applied.
    /// </summary>
    public static ModifierSet Combine(ModifierSet lhs, ModifierSet rhs)
    {
        var result = new ModifierSet
        {
            DamageAll = lhs.DamageAll + rhs.DamageAll,
            Hitpoints = lhs.Hitpoints + rhs.Hitpoints,
            ProductionCost = lhs.ProductionCost + rhs.ProductionCost,
            ProductionTime = lhs.ProductionTime + rhs.ProductionTime,
            TerrainAll = lhs.TerrainAll + rhs.TerrainAll,
            DamageByClass = new Dictionary<ArmorClass, double>(lhs.DamageByClass),
            TerrainByType = new Dictionary<Terrain, double>(lhs.TerrainByType),
        };
        foreach (var (key, value) in rhs.DamageByClass)
        {
            result.DamageByClass[key] = result.DamageByClass.GetValueOrDefault(key) + value;
        }
        foreach (var (key, value) in rhs.TerrainByType)
        {
            result.TerrainByType[key] = result.TerrainByType.GetValueOrDefault(key) + value;
        }
        return result;
    }
}

/// <summary>
/// Applies a doctrine's modifiers to a base (Allies) unit record.
/// </summary>
/// <remarks>
/// Percentages become multipliers. Hitpoints, cost and time are direct scales.
/// Damage is scaled per armour class: the doctrine's general adjustment and the
/// unit's specific adjustment are added together and applied once, per the
/// wiki's stated rule. Terrain strength adjustments are additive on the
/// existing modifier rather than multiplicative, because the game expresses
/// them as percentage points.
/// </remarks>
public static class DoctrineResolver
{
    public static UnitRecord Apply(
        DoctrineModifiers modifiers,
        Doctrine target,
        string unit,
        UnitRecord baseRecord)
    {
        var unitSpecific = modifiers.PerUnit.GetValueOrDefault(unit) ?? new ModifierSet();
        var combined = ModifierSet.Combine(modifiers.Overall, unitSpecific);

        var combat = new DamageProfile[ArmorClassInfo.All.Length];
        for (var index = 0; index < ArmorClassInfo.All.Length; index++)
        {
            var armor = ArmorClassInfo.All[index];
            var profile = baseRecord.Combat[armor];
            var adjustment = combined.DamageAll + combined.DamageByClass.GetValueOrDefault(armor);
            combat[index] = new DamageProfile(
                Scale(profile.Attack, adjustment),
                profile.Defense is { } defense ? Scale(defense, adjustment) : null);
        }

        var terrain = new Dictionary<Terrain, TerrainEffect>(baseRecord.Terrain);
        foreach (var (terrainType, effect) in baseRecord.Terrain)
        {
            var addition = combined.TerrainAll + combined.TerrainByType.GetValueOrDefault(terrainType);
            if (addition == 0) continue;
            terrain[terrainType] = effect with
            {
                StrengthModifier = (effect.StrengthModifier ?? 0) + addition / 100.0,
            };
        }

        return new UnitRecord
        {
            GenericName = baseRecord.GenericName,
            UnitName = baseRecord.UnitName,
            Level = baseRecord.Level,
            Doctrine = target,
            Category = baseRecord.Category,
            ArmorClass = baseRecord.ArmorClass,
            Hitpoints = Scale(baseRecord.Hitpoints, combined.Hitpoints),
            AverageDamage = Scale(baseRecord.AverageDamage, combined.DamageAll),
            Production = new ProductionInfo
            {
                Costs = baseRecord.Production.Costs.ToDictionary(
                    pair => pair.Key,
                    pair => Scale(pair.Value, combined.ProductionCost)),
                MinTimeInSeconds = Scale(baseRecord.Production.MinTimeInSeconds, combined.ProductionTime),
            },
            SpecialProperties = baseRecord.SpecialProperties,
            Combat = new CombatStatistics(combat),
            Terrain = terrain,
            Mode = baseRecord.Mode,
            Provenance = Provenance.Estimated,
        };
    }

    /// <summary>
    /// Applies a percentage adjustment, e.g. Scale(100, -30) is 70. Results are
    /// rounded to one decimal place because the source tables carry one, and
    /// rounding must happen here rather than at display time or the two
    /// platforms would diverge.
    /// </summary>
    public static double Scale(double value, double percent)
    {
        if (percent == 0) return value;
        var result = value * (1 + percent / 100.0);
        return Math.Round(result * 10, MidpointRounding.AwayFromZero) / 10;
    }
}

/// <summary>Resolution outcome for a (unit, level, doctrine) lookup.</summary>
public abstract record CatalogueLookup
{
    public sealed record Found(UnitRecord Record) : CatalogueLookup;

    /// <summary>
    /// This unit is not published at this level — elite levels are
    /// booster-locked and absent from the shipped data.
    /// </summary>
    public sealed record LevelNotPublished(string Unit, IReadOnlyList<int> AvailableLevels) : CatalogueLookup;

    public sealed record UnknownUnit(string Unit) : CatalogueLookup;

    public UnitRecord? RecordOrNull => this is Found found ? found.Record : null;
}

/// <summary>
/// Loads the shared unit catalogue and resolves any (unit, level, doctrine)
/// combination, applying doctrine modifiers where no direct record exists.
/// </summary>
public sealed class UnitCatalogue
{
    private readonly List<UnitRecord> _records = [];
    private readonly Dictionary<string, UnitRecord> _byKey = [];
    private readonly Dictionary<string, UnitRecord> _baseByUnitLevel = [];
    private readonly Dictionary<string, List<int>> _levelsByUnit = [];

    public IReadOnlyList<UnitRecord> Records => _records;

    public IReadOnlyList<string> UnitNames { get; private set; } = [];

    public Dictionary<Doctrine, DoctrineModifiers> DoctrineModifiers { get; private set; } = [];

    public string? LoadError { get; private set; }

    /// <summary>A catalogue with no records, for tests that supply their own.</summary>
    public UnitCatalogue()
    {
    }

    /// <summary>Loads from the catalogue text.</summary>
    public static UnitCatalogue FromText(string text)
    {
        var catalogue = new UnitCatalogue();
        catalogue.Ingest(text);
        return catalogue;
    }

    /// <summary>Loads from a catalogue file.</summary>
    public static UnitCatalogue FromFile(string path) =>
        FromText(File.ReadAllText(path));

    public void Ingest(string text)
    {
        var parsed = new List<UnitRecord>();
        var names = new HashSet<string>(StringComparer.Ordinal);

        foreach (var line in text.Split('\n'))
        {
            if (line.Length == 0) continue;
            var trimmed = line.TrimEnd('\r');
            if (trimmed.Length == 0) continue;
            var record = UnitRecordCoder.Decode(trimmed);
            if (record is null) continue;
            parsed.Add(record);
            names.Add(record.GenericName);
        }

        if (parsed.Count == 0)
            throw new CatalogueException("The unit catalogue contained no records.");

        _records.Clear();
        _records.AddRange(parsed);
        UnitNames = names.OrderBy(name => name, StringComparer.Ordinal).ToArray();

        _levelsByUnit.Clear();
        _byKey.Clear();
        _baseByUnitLevel.Clear();

        foreach (var record in parsed)
        {
            if (!_levelsByUnit.TryGetValue(record.GenericName, out var levels))
            {
                levels = [];
                _levelsByUnit[record.GenericName] = levels;
            }
            levels.Add(record.Level);

            // The first record for a key wins, matching Swift's dictionary
            // assignment order over the same input.
            _byKey.TryAdd(record.Id, record);
            _baseByUnitLevel.TryAdd($"{record.GenericName}|{record.Level}|{record.Mode ?? string.Empty}", record);
        }

        foreach (var levels in _levelsByUnit.Values) levels.Sort();

        DoctrineModifiers = DoctrineModifierTable.BuiltIn();
        LoadError = null;
    }

    public int? HighestLevel(string unit) =>
        _levelsByUnit.TryGetValue(unit, out var levels) && levels.Count > 0 ? levels.Max() : null;

    public IReadOnlyList<int> DescribedLevels(string unit) =>
        _levelsByUnit.TryGetValue(unit, out var levels) ? levels : [];

    /// <summary>
    /// Resolves a unit at a level for a doctrine. A missing level is reported as
    /// such — it is never substituted or interpolated.
    /// </summary>
    public CatalogueLookup Resolve(string unit, int level, Doctrine doctrine, string? mode = null)
    {
        var modeKey = mode ?? string.Empty;

        if (_byKey.TryGetValue($"{doctrine.ToWire()}|{unit}|{level}|{modeKey}", out var direct))
            return new CatalogueLookup.Found(direct);

        if (!_baseByUnitLevel.TryGetValue($"{unit}|{level}|{modeKey}", out var baseRecord))
        {
            return _levelsByUnit.ContainsKey(unit)
                ? new CatalogueLookup.LevelNotPublished(unit, DescribedLevels(unit))
                : new CatalogueLookup.UnknownUnit(unit);
        }

        if (doctrine == Doctrine.Allies) return new CatalogueLookup.Found(baseRecord);

        if (!DoctrineModifiers.TryGetValue(doctrine, out var modifiers))
            return new CatalogueLookup.Found(baseRecord);

        return new CatalogueLookup.Found(
            DoctrineResolver.Apply(modifiers, doctrine, unit, baseRecord));
    }

    /// <summary>Every resolvable record for one unit across all doctrines.</summary>
    public IEnumerable<UnitRecord> Family(string unit) =>
        Enum.GetValues<Doctrine>()
            .SelectMany(doctrine => DescribedLevels(unit)
                .Select(level => Resolve(unit, level, doctrine).RecordOrNull)
                .Where(record => record is not null))
            .Select(record => record!);

    public IEnumerable<UnitRecord> RecordsIn(UnitCategory category) =>
        _records.Where(record => record.Category == category);

    /// <summary>
    /// The category a unit belongs to, for pointing the player at the right
    /// research tab. Null when the unit is not in the catalogue at all.
    /// </summary>
    public UnitCategory? CategoryOf(string unit) =>
        _records.FirstOrDefault(record => record.GenericName == unit)?.Category;

    /// <summary>Every unit name in one category, sorted, for pickers.</summary>
    public IReadOnlyList<string> UnitNamesIn(UnitCategory category) =>
        _records.Where(record => record.Category == category)
            .Select(record => record.GenericName)
            .Distinct()
            .OrderBy(name => name, StringComparer.Ordinal)
            .ToArray();
}

public sealed class CatalogueException : Exception
{
    public CatalogueException(string message) : base(message)
    {
    }
}
