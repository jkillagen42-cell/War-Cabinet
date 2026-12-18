namespace WarCabinet.Core;

/// <summary>
/// A round at a glance: the decisions taken, how accurate the departments
/// have been, the orders still open, the provinces that need attention, and
/// the latest briefing.
/// </summary>
/// <remarks>
/// The digest is read-only. It is computed from the round, its orders and
/// the latest briefing already on hand, changes nothing, and invents no
/// figure: where something is absent it is reported absent. Mirrors
/// CampaignDigest in CampaignDigest.swift.
/// </remarks>
public sealed class CampaignDigest
{
    /// <summary>
    /// Decisions taken: orders approved — including those in progress or
    /// completed — orders rejected, and orders failed.
    /// </summary>
    public int Approved { get; set; }
    public int Rejected { get; set; }
    public int Failed { get; set; }

    /// <summary>Departments with decisions on file, most accurate first.</summary>
    public List<DepartmentAccuracy> Departments { get; set; } = [];

    /// <summary>Orders still open, in the order the Order Centre holds them.</summary>
    public List<Order> OpenOrders { get; set; } = [];

    /// <summary>Owned provinces below the morale watch line, worst first.</summary>
    public List<ProvinceRecord> ProvincesNeedingAttention { get; set; } = [];

    /// <summary>The latest briefing, when the cabinet has met.</summary>
    public Briefing? Briefing { get; set; }

    /// <summary>When intelligence was last collected, as the round records it.</summary>
    public DateTimeOffset? LastCollection { get; set; }

    /// <summary>When the cabinet last met, from the latest briefing.</summary>
    public DateTimeOffset? LastBriefing { get; set; }

    /// <summary>One department's record, as the decisions on file show it.</summary>
    public sealed class DepartmentAccuracy
    {
        public Department Department { get; set; }

        /// <summary>How many of the department's decided orders were approved.</summary>
        public int Approved { get; set; }

        /// <summary>
        /// Decided orders the department proposed in all — approvals,
        /// rejections and failures. Pending and expired orders are not
        /// decisions and count neither way.
        /// </summary>
        public int Total { get; set; }

        /// <summary>The share of decided advice that was taken, 0...1.</summary>
        public double Accuracy => Total > 0 ? (double)Approved / Total : 0;

        /// <summary>
        /// How the digest reads the figure: 70% or better is sound, below
        /// 40% is critical, and the range between is caution.
        /// </summary>
        public OperationalStatus Status =>
            Accuracy >= 0.7 ? OperationalStatus.Sound
            : Accuracy >= 0.4 ? OperationalStatus.Caution
            : OperationalStatus.Critical;
    }

    /// <summary>
    /// The digest for one round, read from the campaign, its orders and the
    /// latest briefing already on hand.
    /// </summary>
    public static CampaignDigest Build(
        Campaign campaign,
        IReadOnlyList<Order> orders,
        Briefing? briefing = null)
    {
        var approved = 0;
        var rejected = 0;
        var failed = 0;
        foreach (var order in orders)
        {
            switch (order.Status)
            {
                case OrderStatus.Approved:
                case OrderStatus.InProgress:
                case OrderStatus.Completed:
                    approved++;
                    break;
                case OrderStatus.Rejected:
                    rejected++;
                    break;
                case OrderStatus.Failed:
                    failed++;
                    break;
            }
        }

        // A department's accuracy is the share of its decided orders that
        // were approved, read from the same history the ranking reads, so
        // the digest and the ranking never disagree about the record.
        var history = new DecisionHistory(orders);
        var departments = new List<DepartmentAccuracy>();
        foreach (var department in DepartmentInfo.All)
        {
            var tally = history.TallyForDepartment(department);
            if (tally.Total == 0) continue;
            departments.Add(new DepartmentAccuracy
            {
                Department = department,
                Approved = tally.Approved,
                Total = tally.Total,
            });
        }
        departments = departments
            .OrderByDescending(entry => entry.Accuracy)
            .ThenByDescending(entry => entry.Total)
            .ThenBy(entry => (int)entry.Department)
            .ToList();

        var attention = campaign.OwnedProvinces
            .Where(province => province.Morale < StrategyRules.WatchMorale)
            .OrderBy(province => province.Morale)
            .ToList();

        return new CampaignDigest
        {
            Approved = approved,
            Rejected = rejected,
            Failed = failed,
            Departments = departments,
            OpenOrders = orders.Where(order => order.Status.IsOpen()).ToList(),
            ProvincesNeedingAttention = attention,
            Briefing = briefing,
            LastCollection = campaign.LastCollection?.EndedAt,
            LastBriefing = briefing?.GeneratedAt,
        };
    }
}
