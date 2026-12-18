namespace WarCabinet.Core;

/// <summary>The cabinet's output for one sitting.</summary>
public sealed class Briefing
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid CampaignId { get; set; }
    public DateTimeOffset GeneratedAt { get; set; } = DateTimeOffset.UtcNow;
    public List<Finding> Findings { get; set; } = [];

    /// <summary>Cross-department conflicts the Chief of Staff identified.</summary>
    public List<Conflict> Conflicts { get; set; } = [];

    /// <summary>The Chief's own summary, in priority order.</summary>
    public List<string> Priorities { get; set; } = [];

    public OperationalStatus NationalStatus { get; set; } = OperationalStatus.Unknown;
    public EvidenceQuality Quality { get; set; } = new();

    public sealed class Conflict
    {
        public Guid Id { get; set; } = Guid.NewGuid();
        public string Title { get; set; } = "";
        public string Detail { get; set; } = "";
        public List<Department> Departments { get; set; } = [];
        public string Resolution { get; set; } = "";
    }

    public sealed class EvidenceQuality
    {
        public int Observed { get; set; }
        public int Estimated { get; set; }
        public int Unreadable { get; set; }

        public int Total => Observed + Estimated + Unreadable;

        public string Summary => Total == 0
            ? "No observations"
            : Unreadable == Total
                ? "Nothing readable"
                : $"{Observed} observed · {Estimated} estimated";
    }

    public IReadOnlyList<Finding> OpenFindings =>
        Findings.Where(finding => finding.Severity != OperationalStatus.Sound).ToArray();
}

/// <summary>
/// Runs the cabinet over a campaign, and turns its advice into orders.
/// </summary>
/// <remarks>
/// A briefing is produced on demand and is never applied to the campaign. Only
/// the player, through the Order Centre, changes anything.
/// </remarks>
public static class Cabinet
{
    public static Briefing Convene(Campaign campaign, DateTimeOffset? now = null)
    {
        var currentTime = now ?? DateTimeOffset.UtcNow;
        var findings = new List<Finding>();

        findings.AddRange(Advisors.Army(campaign, currentTime));
        findings.AddRange(Advisors.Air(campaign));
        findings.AddRange(Advisors.Naval(campaign));
        findings.AddRange(Advisors.Industry(campaign));
        findings.AddRange(Advisors.Production(campaign));
        findings.AddRange(Advisors.Research(campaign));
        findings.AddRange(Advisors.Intelligence(campaign, currentTime));
        findings.AddRange(Advisors.Diplomacy(campaign));
        findings.AddRange(Advisors.Logistics(campaign));
        findings.AddRange(Advisors.StrategicPlanning(campaign));

        // The Chief of Staff reads the whole file and reconciles it.
        var conflicts = DetectConflicts(findings);
        var priorities = RankPriorities(findings, conflicts);
        var status = StrategyRules.Worst(findings.Select(finding => finding.Severity));

        var observed = 0;
        var estimated = 0;
        var unreadable = 0;

        void Tally(Provenance provenance)
        {
            switch (provenance)
            {
                case Provenance.Observed:
                case Provenance.Derived:
                    observed++;
                    break;
                case Provenance.Estimated:
                    estimated++;
                    break;
                case Provenance.Unreadable:
                    unreadable++;
                    break;
            }
        }

        foreach (var province in campaign.Provinces) Tally(province.Provenance);
        foreach (var army in campaign.Armies) Tally(army.Provenance);
        foreach (var entry in campaign.Research) Tally(entry.Provenance);
        foreach (var entry in campaign.Diplomacy) Tally(entry.Provenance);
        foreach (var offer in campaign.Market) Tally(offer.Provenance);
        Tally(campaign.Economy.Provenance);

        return new Briefing
        {
            CampaignId = campaign.Id,
            GeneratedAt = currentTime,
            Findings = findings,
            Conflicts = conflicts,
            Priorities = priorities,
            NationalStatus = status,
            Quality = new Briefing.EvidenceQuality
            {
                Observed = observed,
                Estimated = estimated,
                Unreadable = unreadable,
            },
        };
    }

    /// <summary>
    /// Finds places where two departments are pulling in opposite directions.
    /// </summary>
    /// <remarks>
    /// The rule is deliberately narrow: a conflict is only reported when both
    /// sides are actually proposing something, because a conflict between a
    /// proposal and silence is not a conflict.
    /// </remarks>
    private static List<Briefing.Conflict> DetectConflicts(List<Finding> findings)
    {
        var conflicts = new List<Briefing.Conflict>();
        var proposing = findings.Where(finding => finding.Proposal is not null).ToList();

        // Industry wants to spend on buildings; Production wants to spend on
        // units. Both draw on the same stock.
        var industrySpend = proposing.Any(finding => finding.Department == Department.Industry);
        var productionSpend = proposing.Any(finding => finding.Department == Department.Production);
        if (industrySpend && productionSpend)
        {
            var critical = findings.Any(finding =>
                finding.Severity == OperationalStatus.Critical && finding.Department == Department.Army);
            conflicts.Add(new Briefing.Conflict
            {
                Title = "Industry and Production are competing for the same resources",
                Detail =
                    "Industry proposes construction while Production proposes units. Both draw on the same stock, and starting both risks finishing neither.",
                Departments = [Department.Industry, Department.Production],
                Resolution = critical
                    ? "Army Command has a critical finding. Fund the military proposal first and defer construction until the line is stable."
                    : "Fund construction first if the round has more than ten days left; its return compounds. Fund units first if a front is already active.",
            });
        }

        // Army wants to attack; Logistics is warning about exposure.
        var armyOffensive = proposing.Any(finding => finding.Department == Department.Army);
        var logisticsWarning = findings.Any(finding =>
            finding.Department == Department.Logistics && finding.Severity != OperationalStatus.Sound);
        if (armyOffensive && logisticsWarning)
        {
            conflicts.Add(new Briefing.Conflict
            {
                Title = "Army Command proposes movement while Logistics reports exposure",
                Detail =
                    "An offensive is being proposed at the same time as a supply or exposure warning. Advancing now widens the gap Logistics is already flagging.",
                Departments = [Department.Army, Department.Logistics],
                Resolution =
                    "Sequence them: secure the route first, then advance. An attack that outruns its supply is a gift to the defender.",
            });
        }

        // Research wants a long investment; Army wants units now.
        var researchSpend = proposing.Any(finding => finding.Department == Department.Research);
        if (researchSpend && findings.Any(finding =>
                finding.Department == Department.Army && finding.Severity == OperationalStatus.Critical))
        {
            conflicts.Add(new Briefing.Conflict
            {
                Title = "Research investment against an immediate military emergency",
                Detail = "Research pays back over days. The Army finding is about the next few hours.",
                Departments = [Department.Research, Department.Army],
                Resolution =
                    "Meet the emergency with what exists. Keep research running in its slot — it costs a slot, not the units you already have.",
            });
        }

        // Air and Naval both want production buildings; only some cities can
        // host them, and the same city cannot do both at once.
        var airNeed = proposing.Any(finding => finding.Department == Department.Air);
        var navalNeed = proposing.Any(finding => finding.Department == Department.Naval);
        if (airNeed && navalNeed)
        {
            conflicts.Add(new Briefing.Conflict
            {
                Title = "Air and Naval both need dedicated production",
                Detail =
                    "Aircraft need an Aircraft Factory; ships need a Naval Base. Both are expensive buildings and both compete with Industry upgrades.",
                Departments = [Department.Air, Department.Naval],
                Resolution =
                    "Build the one that answers a threat you can currently see. If neither threat is confirmed, defer both.",
            });
        }

        return conflicts;
    }

    /// <summary>The Chief of Staff's ordered summary.</summary>
    private static List<string> RankPriorities(List<Finding> findings, List<Briefing.Conflict> conflicts)
    {
        var lines = new List<string>();
        var critical = findings.Where(finding => finding.Severity == OperationalStatus.Critical).ToList();
        var caution = findings.Where(finding => finding.Severity == OperationalStatus.Caution).ToList();

        if (critical.Count == 0 && caution.Count == 0)
            lines.Add("Nothing requires your decision. The cabinet has no findings above advisory level.");

        foreach (var finding in critical.Take(3))
            lines.Add($"{finding.Department.ShortTitle()}: {finding.Title}");

        foreach (var finding in caution.Take(3))
            if (critical.Count < 3)
                lines.Add($"{finding.Department.ShortTitle()}: {finding.Title}");

        if (conflicts.Count > 0)
            lines.Add(
                $"{conflicts.Count} departmental conflict{(conflicts.Count == 1 ? "" : "s")} to resolve — see the cabinet meeting.");

        return lines;
    }

    /// <summary>
    /// Turns a briefing's proposals into orders, skipping any that duplicate an
    /// order already on file.
    /// </summary>
    /// <remarks>
    /// Duplicate detection is by DedupeKey, which encodes the action and its
    /// target. Re-running the cabinet on unchanged intelligence therefore
    /// produces nothing new, which is what stops the inbox filling with the same
    /// advice every day.
    /// </remarks>
    public static List<Order> DraftOrders(
        Briefing briefing,
        IReadOnlyList<Order> existing,
        AppSettings settings,
        DateTimeOffset? now = null)
    {
        // While the emergency stop is engaged the cabinet files its advice but
        // proposes nothing actionable.
        if (settings.EmergencyStopEngaged) return [];

        var liveKeys = existing
            .Where(order => order.Status.IsOpen())
            .Select(order => order.DedupeKey)
            .ToHashSet(StringComparer.Ordinal);

        var drafted = new List<Order>();
        var currentTime = now ?? DateTimeOffset.UtcNow;

        foreach (var finding in briefing.Findings)
        {
            if (finding.Proposal is not { } proposal) continue;
            if (liveKeys.Contains(proposal.DedupeKey)) continue;
            if (drafted.Any(order => order.DedupeKey == proposal.DedupeKey)) continue;

            var order = new Order
            {
                CampaignId = briefing.CampaignId,
                Title = finding.Title,
                Department = finding.Department,
                Objective = proposal.Objective,
                DedupeKey = proposal.DedupeKey,
                AffectedTargets = proposal.AffectedTargets,
                RequiredResources = proposal.RequiredResources,
                EstimatedMinutes = proposal.EstimatedMinutes,
                ExpectedBenefit = proposal.ExpectedBenefit,
                Risk = proposal.Risk,
                Confidence = Math.Clamp(finding.Confidence, 0, 1),
                Reasoning = finding.Detail,
                Evidence = finding.Evidence,
                GuidedSteps = proposal.Steps,
                ExpiresAt = currentTime.AddMinutes(settings.OrderExpiryMinutes),
                Status = OrderStatus.Pending,
                CreatedAt = currentTime,
            };
            drafted.Add(order);
        }

        // Critical findings first, then the most confident. The record of what
        // the Supreme Commander has done with earlier orders reweights and
        // reorders the proposals; nothing else about them changes.
        var history = new DecisionHistory(existing);
        return DecisionRanking.Rank(drafted, history);
    }
}

/// <summary>Player preferences that persist across campaigns.</summary>
public sealed class AppSettings
{
    /// <summary>
    /// The emergency stop. While engaged, no order can be approved and the
    /// cabinet is muted: every recommendation becomes a note for the file.
    /// </summary>
    public bool EmergencyStopEngaged { get; set; }

    /// <summary>Minutes before an undecided order expires.</summary>
    public int OrderExpiryMinutes { get; set; } = 480;

    /// <summary>Whether to keep capture sessions short by default.</summary>
    public int CaptureTimeoutSeconds { get; set; } = 600;

    /// <summary>Reduce heavy simulation when the machine reports pressure.</summary>
    public bool RespectThermalState { get; set; } = true;

    /// <summary>Monte Carlo iterations, before pressure adjustment.</summary>
    public int SimulationIterations { get; set; } = 2000;

    public static AppSettings Default() => new();
}
