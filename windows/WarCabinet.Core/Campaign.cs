using System.Text.Json.Serialization;

namespace WarCabinet.Core;

/// <summary>The player's own nation, as recorded for a campaign round.</summary>
public sealed class NationProfile
{
    public string Name { get; set; } = "Unnamed Nation";
    public Doctrine Doctrine { get; set; } = Doctrine.Allies;
    public int DayOfGame { get; set; } = 1;
    public int VictoryPoints { get; set; }
    public int ProvinceCount { get; set; }
    public bool IsPremium { get; set; }

    public static NationProfile Unknown() => new();
}

/// <summary>One province the player owns or has observed.</summary>
public sealed class ProvinceRecord
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public bool IsCapital { get; set; }
    public bool IsUrban { get; set; }

    /// <summary>0...100.</summary>
    public double Morale { get; set; }

    /// <summary>The resource this province produces, if any.</summary>
    public ResourceType? Produces { get; set; }

    public Terrain Terrain { get; set; } = Terrain.Plains;

    /// <summary>Buildings known to exist. Empty when unobserved.</summary>
    public List<BuildingRecord> Buildings { get; set; } = [];

    /// <summary>True when this province has been seen on a friendly-territory screen.</summary>
    public bool IsOwned { get; set; }

    /// <summary>How the record was obtained.</summary>
    public Provenance Provenance { get; set; } = Provenance.Observed;

    /// <summary>When this record was last confirmed on screen.</summary>
    public DateTimeOffset ObservedAt { get; set; } = DateTimeOffset.UtcNow;

    [JsonIgnore]
    public int FortificationLevel =>
        Buildings
            .Where(building =>
                building.Name.Contains("fortification", StringComparison.OrdinalIgnoreCase) ||
                building.Name.Contains("bunker", StringComparison.OrdinalIgnoreCase))
            .Select(building => building.Level)
            .DefaultIfEmpty(0)
            .Max();

    /// <summary>
    /// The game's fortification damage reduction. Each level adds roughly 10%,
    /// capped at the value the wiki's protection panel reports for a maxed
    /// fortification.
    /// </summary>
    [JsonIgnore]
    public double FortificationReduction => Math.Min(0.5, FortificationLevel * 0.1);

    /// <summary>Provinces at or below this morale are at risk of uprising.</summary>
    [JsonIgnore]
    public bool IsMoraleCritical => Morale < 40;
}

public sealed class BuildingRecord
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public int Level { get; set; }
    public int MaxLevel { get; set; }

    [JsonIgnore]
    public bool IsMaxed => Level >= MaxLevel;

    [JsonIgnore]
    public string DisplayName => Level > 0 ? $"{Name} L{Level}" : Name;
}

/// <summary>An army recorded from the map or an army panel.</summary>
public sealed class ArmyRecord
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public string Owner { get; set; } = "";
    public Doctrine Doctrine { get; set; } = Doctrine.Allies;
    public bool IsFriendly { get; set; }
    public List<ArmyUnit> Units { get; set; } = [];
    public Terrain Terrain { get; set; } = Terrain.Plains;

    /// <summary>Province the army is standing in, when known.</summary>
    public string? ProvinceName { get; set; }

    /// <summary>Destination and arrival, when the army is moving.</summary>
    public string? Destination { get; set; }

    public DateTimeOffset? ArrivalAt { get; set; }

    public Provenance Provenance { get; set; } = Provenance.Observed;
    public DateTimeOffset ObservedAt { get; set; } = DateTimeOffset.UtcNow;

    [JsonIgnore]
    public int TotalUnits => Units.Sum(unit => unit.Count);

    public Army AsCombatArmy() =>
        new(Name, Doctrine, Units, Terrain, inCoreProvince: false, fortificationReduction: 0);
}

/// <summary>Where an intelligence report came from.</summary>
public enum IntelSource
{
    DirectObservation,
    EspionageReport,
    SharedIntelligence,
    Inference,
}

/// <summary>
/// Something the player has learned about an opponent.
/// </summary>
/// <remarks>
/// The distinction between IsConfirmed and an estimate is the whole point of
/// this type: the Intelligence general must never present an inference as a
/// sighting.
/// </remarks>
public sealed class IntelReport
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Subject { get; set; } = "";
    public string Summary { get; set; } = "";

    /// <summary>
    /// Confirmed means the player's own screen showed it, or an in-game
    /// espionage report stated it.
    /// </summary>
    public bool IsConfirmed { get; set; }

    public IntelSource Source { get; set; } = IntelSource.Inference;
    public int DayOfGame { get; set; }
    public DateTimeOffset RecordedAt { get; set; } = DateTimeOffset.UtcNow;
}

/// <summary>Resource stock and hourly income, as read from the resource bar.</summary>
public sealed class EconomySnapshot
{
    public Dictionary<ResourceType, double> Stock { get; set; } = [];
    public Dictionary<ResourceType, double> HourlyIncome { get; set; } = [];
    public Provenance Provenance { get; set; } = Provenance.Unreadable;
    public DateTimeOffset ObservedAt { get; set; } = DateTimeOffset.MinValue;

    public double? StockOf(ResourceType resource) =>
        Stock.TryGetValue(resource, out var value) ? value : null;

    public double? IncomeOf(ResourceType resource) =>
        HourlyIncome.TryGetValue(resource, out var value) ? value : null;

    [JsonIgnore]
    public bool IsEmpty => Stock.Count == 0 && HourlyIncome.Count == 0;

    public static EconomySnapshot Unknown() => new();
}

/// <summary>A unit or building currently in a production queue.</summary>
public sealed class ProductionItem
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string ItemName { get; set; } = "";
    public string CityName { get; set; } = "";
    public DateTimeOffset? CompletesAt { get; set; }
    public int Quantity { get; set; } = 1;
    public bool IsBuilding { get; set; }
}

/// <summary>A record of one collection session.</summary>
public sealed class CollectionRecord
{
    public DateTimeOffset StartedAt { get; set; }
    public DateTimeOffset EndedAt { get; set; }
    public int FramesRead { get; set; }
    public int FramesUnreadable { get; set; }
    public int RecordsCreated { get; set; }
    public int RecordsUpdated { get; set; }

    [JsonIgnore]
    public TimeSpan Duration => EndedAt - StartedAt;
}

/// <summary>One research entry read from the research tree panel.</summary>
/// <remarks>
/// Entries are recorded when the panel was actually read. An entry exists only
/// when the unit, level, day of availability and cost were all legible;
/// otherwise nothing is recorded and the extractor reports the missing figure.
/// </remarks>
public sealed class ResearchEntry
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Unit { get; set; } = "";
    public int Level { get; set; }

    /// <summary>The day of the round on which this level becomes available.</summary>
    public int DayOfAvailability { get; set; }

    public Dictionary<ResourceType, double> Cost { get; set; } = [];
    public Provenance Provenance { get; set; } = Provenance.Observed;
    public DateTimeOffset ObservedAt { get; set; } = DateTimeOffset.UtcNow;
}

/// <summary>A nation's relation to the player, as shown on the diplomacy list.</summary>
public enum DiplomaticRelation
{
    War,
    Peace,
    RightOfWay,
    SharedMap,
    SharedIntelligence,
    Coalition,
    Alliance,
    Unknown,
}

public static class DiplomaticRelationInfo
{
    public static string ToWire(this DiplomaticRelation relation) => relation switch
    {
        DiplomaticRelation.War => "War",
        DiplomaticRelation.Peace => "Peace",
        DiplomaticRelation.RightOfWay => "Right of Way",
        DiplomaticRelation.SharedMap => "Shared Map",
        DiplomaticRelation.SharedIntelligence => "Shared Intelligence",
        DiplomaticRelation.Coalition => "Coalition",
        DiplomaticRelation.Alliance => "Alliance",
        DiplomaticRelation.Unknown => "Unknown",
        _ => relation.ToString(),
    };

    /// <summary>How the Diplomacy department reads the relation.</summary>
    public static OperationalStatus Status(this DiplomaticRelation relation) => relation switch
    {
        DiplomaticRelation.War => OperationalStatus.Critical,
        DiplomaticRelation.Peace or DiplomaticRelation.RightOfWay
            or DiplomaticRelation.SharedMap or DiplomaticRelation.SharedIntelligence =>
            OperationalStatus.Caution,
        DiplomaticRelation.Coalition or DiplomaticRelation.Alliance => OperationalStatus.Sound,
        _ => OperationalStatus.Unknown,
    };
}

/// <summary>One nation's relation to the player, read from the diplomacy list.</summary>
public sealed class DiplomacyEntry
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Nation { get; set; } = "";
    public DiplomaticRelation Relation { get; set; } = DiplomaticRelation.Unknown;
    public Provenance Provenance { get; set; } = Provenance.Observed;
    public DateTimeOffset ObservedAt { get; set; } = DateTimeOffset.UtcNow;
}

/// <summary>Whether a market offer is to buy or to sell the resource.</summary>
public enum MarketDirection
{
    Buy,
    Sell,
}

public static class MarketDirectionInfo
{
    public static string ToWire(this MarketDirection direction) => direction switch
    {
        MarketDirection.Buy => "Buy",
        MarketDirection.Sell => "Sell",
        _ => direction.ToString(),
    };
}

/// <summary>One offer read from the stock market panel.</summary>
/// <remarks>
/// An offer is recorded only when the resource, the quantity, the price and the
/// direction were all legible; otherwise nothing is recorded and the extractor
/// reports which figure could not be read.
/// </remarks>
public sealed class MarketOffer
{
    public Guid Id { get; set; } = Guid.NewGuid();

    /// <summary>The resource being traded.</summary>
    public ResourceType Resource { get; set; } = ResourceType.Food;

    /// <summary>How much of the resource the offer is for.</summary>
    public double Quantity { get; set; }

    /// <summary>What the offer costs, as the market screen showed it.</summary>
    public double Price { get; set; }

    public MarketDirection Direction { get; set; } = MarketDirection.Buy;
    public Provenance Provenance { get; set; } = Provenance.Observed;
    public DateTimeOffset ObservedAt { get; set; } = DateTimeOffset.UtcNow;
}

/// <summary>
/// One game round. Separate rounds are separate campaigns, because the game
/// itself keeps them apart and mixing their intelligence would be worse than
/// keeping none.
/// </summary>
public sealed class Campaign
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public NationProfile Nation { get; set; } = NationProfile.Unknown();
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt { get; set; } = DateTimeOffset.UtcNow;

    public List<ProvinceRecord> Provinces { get; set; } = [];
    public List<ArmyRecord> Armies { get; set; } = [];
    public List<IntelReport> Intel { get; set; } = [];
    public EconomySnapshot Economy { get; set; } = EconomySnapshot.Unknown();
    public List<ProductionItem> Production { get; set; } = [];

    /// <summary>Research entries read from the research tree panel.</summary>
    public List<ResearchEntry> Research { get; set; } = [];

    /// <summary>Nations' relations read from the diplomacy list.</summary>
    public List<DiplomacyEntry> Diplomacy { get; set; } = [];

    /// <summary>Offers read from the stock market panel.</summary>
    public List<MarketOffer> Market { get; set; } = [];

    /// <summary>
    /// Standing orders from the Supreme Commander, which every general reads
    /// before forming a recommendation.
    /// </summary>
    public List<string> Objectives { get; set; } = [];

    /// <summary>The last time intelligence was collected, and how much arrived.</summary>
    public CollectionRecord? LastCollection { get; set; }

    [JsonIgnore]
    public IEnumerable<ArmyRecord> FriendlyArmies => Armies.Where(army => army.IsFriendly);

    [JsonIgnore]
    public IEnumerable<ArmyRecord> EnemyArmies => Armies.Where(army => !army.IsFriendly);

    [JsonIgnore]
    public IEnumerable<ProvinceRecord> OwnedProvinces => Provinces.Where(province => province.IsOwned);

    [JsonIgnore]
    public double? AverageMorale
    {
        get
        {
            var owned = OwnedProvinces.ToList();
            if (owned.Count == 0) return null;
            return owned.Sum(province => province.Morale) / owned.Count;
        }
    }

    /// <summary>Provinces that need attention, worst first.</summary>
    [JsonIgnore]
    public IReadOnlyList<ProvinceRecord> CriticalProvinces =>
        OwnedProvinces
            .Where(province => province.IsMoraleCritical)
            .OrderBy(province => province.Morale)
            .ToArray();

    /// <summary>Total units fielded, across all friendly armies.</summary>
    [JsonIgnore]
    public int FriendlyUnitCount => FriendlyArmies.Sum(army => army.TotalUnits);

    /// <summary>The armour-class mix of the player's whole army, by unit count.</summary>
    public Dictionary<ArmorClass, int> FriendlyComposition()
    {
        var counts = new Dictionary<ArmorClass, int>();
        foreach (var army in FriendlyArmies)
        {
            foreach (var unit in army.Units)
            {
                var record = UnitCatalogueRegistry.Shared
                    .Resolve(unit.Unit, unit.Level, army.Doctrine).RecordOrNull;
                if (record is null) continue;
                counts[record.ArmorClass] = counts.GetValueOrDefault(record.ArmorClass) + unit.Count;
            }
        }
        return counts;
    }

    public static Campaign Create(string name, Doctrine doctrine = Doctrine.Allies)
    {
        var nation = NationProfile.Unknown();
        nation.Doctrine = doctrine;
        return new Campaign { Name = name, Nation = nation };
    }
}
