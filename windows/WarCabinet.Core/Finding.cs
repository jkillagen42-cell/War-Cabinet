using System.Globalization;

namespace WarCabinet.Core;

/// <summary>One thing a general noticed, before it becomes an order.</summary>
public sealed class Finding
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Department Department { get; set; }
    public string Title { get; set; } = "";
    public string Detail { get; set; } = "";
    public OperationalStatus Severity { get; set; } = OperationalStatus.Unknown;

    /// <summary>0...1. Held down by the quality of the evidence behind it.</summary>
    public double Confidence { get; set; } = 0.5;

    /// <summary>Ids of the campaign records this rests on.</summary>
    public List<Guid> Evidence { get; set; } = [];

    /// <summary>Set when the finding warrants a concrete order.</summary>
    public OrderProposal? Proposal { get; set; }

    public sealed class OrderProposal
    {
        public string Objective { get; set; } = "";
        public string DedupeKey { get; set; } = "";
        public List<string> AffectedTargets { get; set; } = [];
        public Dictionary<ResourceType, double> RequiredResources { get; set; } = [];
        public int EstimatedMinutes { get; set; }
        public string ExpectedBenefit { get; set; } = "";
        public string Risk { get; set; } = "";
        public List<GuidedStep> Steps { get; set; } = [];
    }
}

/// <summary>
/// Shared thresholds and arithmetic the departments use.
/// </summary>
/// <remarks>
/// Keeping these in one place means every general judges readiness the same way,
/// so a red light in one department is a red light in all of them.
/// </remarks>
public static class StrategyRules
{
    /// <summary>Morale below this is treated as an uprising risk.</summary>
    public const double CriticalMorale = 40;

    /// <summary>Morale below this is worth watching.</summary>
    public const double WatchMorale = 60;

    /// <summary>
    /// The scale of army the game's combat formula can use without efficiency
    /// loss. Beyond ten units an army cannot bring all of them to bear.
    /// </summary>
    public const int FullEfficiencyStackSize = 10;

    /// <summary>Resource stock, in hours of income, below which a shortage is called.</summary>
    public const double ShortageHours = 6;

    /// <summary>Resource stock, in hours of income, above which a surplus is called.</summary>
    public const double SurplusHours = 24;

    /// <summary>A figure in the compact form the game's screens use, as "1.2k".</summary>
    public static string CompactFigure(double value)
    {
        if (value >= 1_000_000)
            return (value / 1_000_000).ToString("0.0", CultureInfo.InvariantCulture) + "M";
        if (value >= 1_000)
            return (value / 1_000).ToString("0.0", CultureInfo.InvariantCulture) + "k";
        return value.ToString("0", CultureInfo.InvariantCulture);
    }

    /// <summary>How old intelligence may be before it stops counting as current.</summary>
    public static readonly TimeSpan IntelligenceFreshness = TimeSpan.FromHours(12);

    /// <summary>
    /// The worst status among a set, for rolling department health up into a
    /// national picture.
    /// </summary>
    public static OperationalStatus Worst(IEnumerable<OperationalStatus> statuses)
    {
        var list = statuses.ToList();
        if (list.Contains(OperationalStatus.Critical)) return OperationalStatus.Critical;
        if (list.Contains(OperationalStatus.Caution)) return OperationalStatus.Caution;
        if (list.Contains(OperationalStatus.Sound)) return OperationalStatus.Sound;
        return OperationalStatus.Unknown;
    }

    /// <summary>Whether a set of observations is recent enough to reason from.</summary>
    public static bool IsFresh(DateTimeOffset date, DateTimeOffset? now = null) =>
        (now ?? DateTimeOffset.UtcNow) - date < IntelligenceFreshness;

    /// <summary>Hours of production left at the current stock and income.</summary>
    public static double? HoursRemaining(double? stock, double? income)
    {
        if (stock is null || income is null || income <= 0) return null;
        return stock / income;
    }

    /// <summary>Descriptive multiplier label for a terrain strength modifier.</summary>
    public static string TerrainLabel(double? modifier)
    {
        if (modifier is null || modifier == 0) return "no bonus";
        var percent = (int)Math.Round(modifier.Value * 100);
        return percent > 0 ? $"+{percent}%" : $"{percent}%";
    }
}
