using System.Text.Json.Serialization;

namespace WarCabinet.Core;

// The types below mirror the Swift model in
// "War Cabinet Mobile/Domain/GameModels.swift". Names, casing and the JSON
// representation are kept identical on purpose: a campaign exported by the
// iPhone must decode on Windows without translation, and vice versa.
//
// Where Swift uses an enum's raw string for JSON, C# uses an explicit
// [JsonConverter] over the same strings, so the wire format is the shared
// contract rather than an accident of language defaults.

/// <summary>The four Call of War doctrines.</summary>
public enum Doctrine
{
    Allies,
    Axis,
    Comintern,
    PanAsian,
}

public static class DoctrineNames
{
    /// <summary>
    /// The wire strings. Swift's enum raw values are the display names, and
    /// these strings are what appear in exported campaigns.
    /// </summary>
    public static string ToWire(this Doctrine doctrine) => doctrine switch
    {
        Doctrine.Allies => "Allies",
        Doctrine.Axis => "Axis",
        Doctrine.Comintern => "Comintern",
        Doctrine.PanAsian => "Pan-Asian",
        _ => throw new ArgumentOutOfRangeException(nameof(doctrine)),
    };

    public static Doctrine ParseDoctrine(string value) => value switch
    {
        "Allies" => Doctrine.Allies,
        "Axis" => Doctrine.Axis,
        "Comintern" => Doctrine.Comintern,
        "Pan-Asian" => Doctrine.PanAsian,
        _ => throw new FormatException($"Unknown doctrine '{value}'"),
    };

    public static string ShortName(this Doctrine doctrine) => doctrine switch
    {
        Doctrine.Allies => "ALL",
        Doctrine.Axis => "AXS",
        Doctrine.Comintern => "COM",
        Doctrine.PanAsian => "PAN",
        _ => "???",
    };
}

/// <summary>
/// Armour classes damage is calculated against. `Buildings`, `ProvinceMorale`
/// and `Rocket` are valid damage targets but are not fielded units.
/// </summary>
public enum ArmorClass
{
    Unarmored,
    LightArmor,
    HeavyArmor,
    Airplane,
    Ship,
    Submarine,
    Buildings,
    ProvinceMorale,
    Rocket,
}

public static class ArmorClassInfo
{
    /// <summary>
    /// The declaration order. This ordering is load-bearing: the compact
    /// catalogue stores combat figures as flat pairs in this order, and damage
    /// iteration follows it.
    /// </summary>
    public static readonly ArmorClass[] All =
    [
        ArmorClass.Unarmored,
        ArmorClass.LightArmor,
        ArmorClass.HeavyArmor,
        ArmorClass.Airplane,
        ArmorClass.Ship,
        ArmorClass.Submarine,
        ArmorClass.Buildings,
        ArmorClass.ProvinceMorale,
        ArmorClass.Rocket,
    ];

    /// <summary>The classes that appear in army composition.</summary>
    public static readonly ArmorClass[] Fielded =
    [
        ArmorClass.Unarmored,
        ArmorClass.LightArmor,
        ArmorClass.HeavyArmor,
        ArmorClass.Airplane,
        ArmorClass.Ship,
        ArmorClass.Submarine,
    ];

    public static string ToWire(this ArmorClass armor) => armor.ToString();

    public static string DisplayName(this ArmorClass armor) => armor switch
    {
        ArmorClass.Unarmored => "Unarmored",
        ArmorClass.LightArmor => "Light Armor",
        ArmorClass.HeavyArmor => "Heavy Armor",
        ArmorClass.Airplane => "Aircraft",
        ArmorClass.Ship => "Ship",
        ArmorClass.Submarine => "Submarine",
        ArmorClass.Buildings => "Buildings",
        ArmorClass.ProvinceMorale => "Morale",
        ArmorClass.Rocket => "Rocket",
        _ => armor.ToString(),
    };

    public static ArmorClass ParseArmor(string value) => value switch
    {
        "Unarmored" => ArmorClass.Unarmored,
        "LightArmor" => ArmorClass.LightArmor,
        "HeavyArmor" => ArmorClass.HeavyArmor,
        "Airplane" => ArmorClass.Airplane,
        "Ship" => ArmorClass.Ship,
        "Submarine" => ArmorClass.Submarine,
        "Buildings" => ArmorClass.Buildings,
        "ProvinceMorale" => ArmorClass.ProvinceMorale,
        "Rocket" => ArmorClass.Rocket,
        _ => throw new FormatException($"Unknown armour class '{value}'"),
    };
}

public enum Terrain
{
    Plains,
    Hills,
    Mountains,
    Forest,
    Urban,
    Sea,
    EnemyTerritory,
}

public static class TerrainInfo
{
    /// <summary>
    /// Declaration order, matching the catalogue's terrain index.
    /// </summary>
    public static readonly Terrain[] All =
    [
        Terrain.Plains,
        Terrain.Hills,
        Terrain.Mountains,
        Terrain.Forest,
        Terrain.Urban,
        Terrain.Sea,
        Terrain.EnemyTerritory,
    ];

    public static string ToWire(this Terrain terrain) => terrain switch
    {
        Terrain.Plains => "plains",
        Terrain.Hills => "hills",
        Terrain.Mountains => "mountains",
        Terrain.Forest => "forest",
        Terrain.Urban => "urban",
        Terrain.Sea => "sea",
        Terrain.EnemyTerritory => "enemyTerritory",
        _ => terrain.ToString(),
    };

    public static string DisplayName(this Terrain terrain) => terrain switch
    {
        Terrain.Plains => "Plains",
        Terrain.Hills => "Hills",
        Terrain.Mountains => "Mountains",
        Terrain.Forest => "Forest",
        Terrain.Urban => "Urban",
        Terrain.Sea => "Sea",
        Terrain.EnemyTerritory => "Enemy Territory",
        _ => terrain.ToString(),
    };
}

public enum ResourceType
{
    Food,
    Goods,
    Metal,
    Oil,
    RareMaterials,
    Manpower,
    Money,
}

public static class ResourceInfo
{
    public static readonly ResourceType[] All =
    [
        ResourceType.Food,
        ResourceType.Goods,
        ResourceType.Metal,
        ResourceType.Oil,
        ResourceType.RareMaterials,
        ResourceType.Manpower,
        ResourceType.Money,
    ];

    /// <summary>The five resources shown in the game's top bar.</summary>
    public static readonly ResourceType[] Stockpiled =
    [
        ResourceType.Food,
        ResourceType.Goods,
        ResourceType.Metal,
        ResourceType.Oil,
        ResourceType.RareMaterials,
    ];

    public static string ToWire(this ResourceType resource) => resource switch
    {
        ResourceType.Food => "food",
        ResourceType.Goods => "goods",
        ResourceType.Metal => "metal",
        ResourceType.Oil => "oil",
        ResourceType.RareMaterials => "rareMaterials",
        ResourceType.Manpower => "manpower",
        ResourceType.Money => "money",
        _ => resource.ToString(),
    };

    public static string DisplayName(this ResourceType resource) => resource switch
    {
        ResourceType.Food => "Food",
        ResourceType.Goods => "Goods",
        ResourceType.Metal => "Metal",
        ResourceType.Oil => "Oil",
        ResourceType.RareMaterials => "Rare Materials",
        ResourceType.Manpower => "Manpower",
        ResourceType.Money => "Money",
        _ => resource.ToString(),
    };

    public static ResourceType? ParseResource(string text) => text switch
    {
        "food" => ResourceType.Food,
        "goods" => ResourceType.Goods,
        "metal" => ResourceType.Metal,
        "oil" => ResourceType.Oil,
        "rareMaterials" => ResourceType.RareMaterials,
        "manpower" => ResourceType.Manpower,
        "money" => ResourceType.Money,
        _ => null,
    };
}

public enum UnitCategory
{
    Infantry,
    Ordnance,
    Tanks,
    Aircraft,
    Naval,
    Secret,
}

public static class UnitCategoryInfo
{
    public static readonly UnitCategory[] All =
    [
        UnitCategory.Infantry,
        UnitCategory.Ordnance,
        UnitCategory.Tanks,
        UnitCategory.Aircraft,
        UnitCategory.Naval,
        UnitCategory.Secret,
    ];

    public static string ToWire(this UnitCategory category) => category.ToString();

    public static UnitCategory ParseCategory(string value) => value switch
    {
        "Infantry" => UnitCategory.Infantry,
        "Ordnance" => UnitCategory.Ordnance,
        "Tanks" => UnitCategory.Tanks,
        "Aircraft" => UnitCategory.Aircraft,
        "Naval" => UnitCategory.Naval,
        "Secret" => UnitCategory.Secret,
        _ => throw new FormatException($"Unknown category '{value}'"),
    };

    public static string BuildingName(this UnitCategory category) => category switch
    {
        UnitCategory.Infantry => "Barracks",
        UnitCategory.Ordnance => "Ordnance Foundry",
        UnitCategory.Tanks => "Tank Plant",
        UnitCategory.Aircraft => "Aircraft Factory",
        UnitCategory.Naval => "Naval Base",
        UnitCategory.Secret => "Secret Lab",
        _ => category.ToString(),
    };
}

/// <summary>A unit's damage against one armour class, for both stances.</summary>
public readonly record struct DamageProfile(double Attack, double? Defense);

public readonly struct CombatStatistics
{
    private readonly DamageProfile[] _values;

    public CombatStatistics(DamageProfile[] values)
    {
        // Always indexed by ArmorClass.All order so a lookup cannot silently
        // read the wrong class.
        _values = values.Length == ArmorClassInfo.All.Length
            ? values
            : throw new ArgumentException("Combat statistics must cover every armour class", nameof(values));
    }

    public DamageProfile this[ArmorClass armor] => _values[(int)armor];

    public double AttackAgainst(ArmorClass armor) => this[armor].Attack;

    public double DefenseAgainst(ArmorClass armor) => this[armor].Defense ?? 0;
}

/// <summary>How a unit performs on one terrain type.</summary>
public readonly record struct TerrainEffect(
    double? Health,
    double? AttackModifier,
    double? SpeedModifier,
    double? StrengthModifier)
{
    public static TerrainEffect None => new(null, null, null, null);
}

/// <summary>
/// Where a number came from. The spine of the app's honesty: a figure is either
/// something the player's screen showed, something the documented rules
/// produce, or it is unknown. There is no fourth state.
/// </summary>
public enum Provenance
{
    /// <summary>Read directly from a captured game panel.</summary>
    Observed,

    /// <summary>Computed from observed values using documented game rules.</summary>
    Derived,

    /// <summary>Shipped catalogue figure whose doctrine is estimated.</summary>
    Estimated,

    /// <summary>The panel was captured but could not be read.</summary>
    Unreadable,
}

public static class ProvenanceInfo
{
    public static string Label(this Provenance provenance) => provenance switch
    {
        Provenance.Observed => "Observed",
        Provenance.Derived => "Derived",
        Provenance.Estimated => "Estimated",
        Provenance.Unreadable => "Unreadable",
        _ => provenance.ToString(),
    };

    /// <summary>
    /// Whether a value carrying this provenance may be used in a calculation
    /// that leads to a recommendation.
    /// </summary>
    public static bool IsUsable(this Provenance provenance) =>
        provenance is Provenance.Observed or Provenance.Derived;
}

/// <summary>Operational readiness, used for every status indicator.</summary>
public enum OperationalStatus
{
    Sound,
    Caution,
    Critical,
    Unknown,
}

public static class OperationalStatusInfo
{
    public static string Label(this OperationalStatus status) => status switch
    {
        OperationalStatus.Sound => "Sound",
        OperationalStatus.Caution => "Caution",
        OperationalStatus.Critical => "Critical",
        OperationalStatus.Unknown => "Unknown",
        _ => status.ToString(),
    };

    /// <summary>Hex colours from the shared command theme.</summary>
    public static string ColorHex(this OperationalStatus status) => status switch
    {
        OperationalStatus.Sound => "#5FBF72",
        OperationalStatus.Caution => "#D9A340",
        OperationalStatus.Critical => "#C7503F",
        OperationalStatus.Unknown => "#5E7A85",
        _ => "#5E7A85",
    };
}
