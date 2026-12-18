namespace WarCabinet.Core;

/// <summary>One piece of text found in a frame, with where it was.</summary>
public readonly record struct RecognisedText(string Text, double MidY, double Confidence);

/// <summary>The distinct screens the app knows how to read.</summary>
public enum PanelKind
{
    ResourceBar,
    Province,
    ArmyComposition,
    ArmyInfo,
    ProductionQueue,
    ConstructionQueue,
    ResearchTree,
    Diplomacy,
    EspionageReport,
    Market,
    MainMap,
    Unknown,
}

public sealed class Classification
{
    public PanelKind Kind { get; init; } = PanelKind.Unknown;
    public double Score { get; init; }
    public PanelKind? RunnerUp { get; init; }
    public double? RunnerUpScore { get; init; }

    /// <summary>
    /// True when the winner is not clearly ahead of the runner-up, which is
    /// worth telling the player because it means the read may be wrong.
    /// </summary>
    public bool IsAmbiguous => RunnerUpScore is { } runnerUp && Score - runnerUp < 1.0;
}

/// <summary>
/// Decides which game panel a frame shows, from its text alone.
/// </summary>
/// <remarks>
/// Deterministic and rule-based on purpose: fast, auditable, and — most
/// importantly — able to decline. A frame that matches nothing is returned as
/// Unknown rather than forced into the nearest category and mined for false
/// records. Ported from PanelClassifier.swift with the same signatures and
/// threshold.
/// </remarks>
public static class PanelClassifier
{
    private static readonly Dictionary<PanelKind, (string Term, double Weight)[]> Signatures = new()
    {
        [PanelKind.ResourceBar] =
        [
            ("food", 1.0), ("goods", 1.0), ("metal", 1.0), ("oil", 1.0),
            ("rare materials", 1.4), ("manpower", 1.2), ("money", 0.8),
        ],
        [PanelKind.Province] =
        [
            ("morale", 1.6), ("province", 1.2), ("victory points", 1.4),
            ("buildings", 1.0), ("resources", 0.6),
        ],
        [PanelKind.ArmyComposition] =
        [
            ("units", 1.0), ("split army", 1.8), ("merge", 1.0),
            ("move", 0.6), ("attack", 0.6), ("hitpoints", 1.2),
        ],
        [PanelKind.ArmyInfo] =
        [
            ("damage potential", 2.2), ("damage efficiency", 2.2),
            ("protection", 1.4), ("armor class", 1.8), ("vs unarmored", 1.6),
            ("vs heavy armor", 1.6), ("vs light armor", 1.6),
        ],
        [PanelKind.ProductionQueue] =
        [
            ("production", 1.4), ("queue", 1.2), ("build", 0.8),
            ("remaining", 0.8), ("barracks", 1.2), ("tank plant", 1.4),
            ("aircraft factory", 1.4), ("ordnance foundry", 1.4), ("naval base", 1.4),
        ],
        [PanelKind.ConstructionQueue] =
        [
            ("construction", 1.6), ("upgrade", 1.2), ("industry", 1.4),
            ("infrastructure", 1.2), ("fortification", 1.4), ("bunker", 1.4),
        ],
        [PanelKind.ResearchTree] =
        [
            ("research", 1.8), ("technology", 1.2), ("blueprint", 1.4),
            ("elite", 1.0), ("day of availability", 1.8),
        ],
        [PanelKind.Diplomacy] =
        [
            ("diplomacy", 1.8), ("coalition", 1.6), ("right of way", 1.8),
            ("shared map", 1.6), ("shared intelligence", 1.8), ("war", 0.8),
            ("peace", 0.8), ("alliance", 1.2),
        ],
        [PanelKind.EspionageReport] =
        [
            ("espionage", 1.8), ("spy", 1.4), ("spies", 1.4),
            ("agents", 1.2), ("report", 0.8), ("reveal", 1.0),
        ],
        [PanelKind.Market] =
        [
            ("market", 1.6), ("offer", 1.2), ("sell", 1.0), ("buy", 1.0),
            ("price", 1.0), ("trades", 1.0),
        ],
        [PanelKind.MainMap] =
        [
            ("day", 0.6), ("map", 1.0), ("provinces", 0.8),
        ],
    };

    /// <summary>The minimum score a panel needs before it is accepted.</summary>
    public const double AcceptanceThreshold = 2.0;

    public static Classification Classify(IReadOnlyList<RecognisedText> text)
    {
        var haystack = string.Join(" ", text.Select(item => item.Text.ToLowerInvariant()));
        if (haystack.Length == 0) return new Classification();

        var scores = new List<(PanelKind Kind, double Score)>();
        foreach (var (kind, terms) in Signatures)
        {
            var score = 0.0;
            foreach (var (term, weight) in terms)
                if (haystack.Contains(term, StringComparison.Ordinal)) score += weight;
            scores.Add((kind, score));
        }

        var ordered = scores.OrderByDescending(pair => pair.Score).ToList();
        var best = ordered[0];
        (PanelKind Kind, double Score)? second = ordered.Count > 1 ? ordered[1] : null;

        if (best.Score < AcceptanceThreshold)
        {
            return new Classification
            {
                Kind = PanelKind.Unknown,
                Score = best.Score,
                RunnerUp = second?.Kind,
                RunnerUpScore = second?.Score,
            };
        }

        return new Classification
        {
            Kind = best.Kind,
            Score = best.Score,
            RunnerUp = second?.Kind,
            RunnerUpScore = second?.Score,
        };
    }

    public static string CaptureHint(PanelKind kind) => kind switch
    {
        PanelKind.ResourceBar => "The main map, with the resource bar visible at the top.",
        PanelKind.Province => "A province selected, with its panel open.",
        PanelKind.ArmyComposition => "An army selected, with its unit list showing.",
        PanelKind.ArmyInfo => "An army selected, then the info button for its combat values.",
        PanelKind.ProductionQueue => "A city's build menu, with the production queue showing.",
        PanelKind.ConstructionQueue => "A city's buildings panel.",
        PanelKind.ResearchTree => "The research panel, with a category open.",
        PanelKind.Diplomacy => "The diplomacy list from the More menu.",
        PanelKind.EspionageReport => "The espionage Reports tab.",
        PanelKind.Market => "The stock market.",
        PanelKind.MainMap => "The map, zoomed out enough to see army markers.",
        PanelKind.Unknown => "Any game screen.",
        _ => "Any game screen.",
    };
}
