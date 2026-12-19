using System.Text.Json.Serialization;

namespace WarCabinet.Core;

/// <summary>The cabinet. Each department is a general with a defined remit.</summary>
public enum Department
{
    ChiefOfStaff,
    Army,
    Air,
    Naval,
    Industry,
    Production,
    Research,
    Intelligence,
    Diplomacy,
    Logistics,
    StrategicPlanning,
}

public static class DepartmentInfo
{
    public static readonly Department[] All =
    [
        Department.ChiefOfStaff,
        Department.Army,
        Department.Air,
        Department.Naval,
        Department.Industry,
        Department.Production,
        Department.Research,
        Department.Intelligence,
        Department.Diplomacy,
        Department.Logistics,
        Department.StrategicPlanning,
    ];

    /// <summary>The wire string, matching Swift's raw value.</summary>
    public static string ToWire(this Department department) => department switch
    {
        Department.ChiefOfStaff => "Chief of Staff",
        Department.Army => "Army Command",
        Department.Air => "Air Command",
        Department.Naval => "Naval Command",
        Department.Industry => "Industry",
        Department.Production => "Production",
        Department.Research => "Research",
        Department.Intelligence => "Intelligence",
        Department.Diplomacy => "Diplomacy",
        Department.Logistics => "Logistics",
        Department.StrategicPlanning => "Strategic Planning",
        _ => department.ToString(),
    };

    public static Department ParseDepartment(string value) => value switch
    {
        "Chief of Staff" => Department.ChiefOfStaff,
        "Army Command" => Department.Army,
        "Air Command" => Department.Air,
        "Naval Command" => Department.Naval,
        "Industry" => Department.Industry,
        "Production" => Department.Production,
        "Research" => Department.Research,
        "Intelligence" => Department.Intelligence,
        "Diplomacy" => Department.Diplomacy,
        "Logistics" => Department.Logistics,
        "Strategic Planning" => Department.StrategicPlanning,
        _ => throw new FormatException($"Unknown department '{value}'"),
    };

    public static string ShortTitle(this Department department) => department switch
    {
        Department.ChiefOfStaff => "Chief",
        Department.Army => "Army",
        Department.Air => "Air",
        Department.Naval => "Naval",
        Department.Industry => "Industry",
        Department.Production => "Production",
        Department.Research => "Research",
        Department.Intelligence => "Intel",
        Department.Diplomacy => "Diplomacy",
        Department.Logistics => "Logistics",
        Department.StrategicPlanning => "Planning",
        _ => department.ToString(),
    };

    public static string Remit(this Department department) => department switch
    {
        Department.ChiefOfStaff =>
            "Coordinates the cabinet, resolves conflicting advice, and issues the daily briefing.",
        Department.Army =>
            "Army composition, positioning, defensive gaps, and the odds of every land engagement.",
        Department.Air =>
            "Air superiority, interception, patrol coverage, and airfield reach.",
        Department.Naval =>
            "Fleet composition, coastal defence, convoy protection, and blockade.",
        Department.Industry =>
            "Which buildings to raise, in which province, and what each pays back.",
        Department.Production =>
            "What to build, where, and whether it is worth the resources.",
        Department.Research =>
            "The technology roadmap, weighed against what the doctrine rewards.",
        Department.Intelligence =>
            "What is known, what is guessed, and what is still dark.",
        Department.Diplomacy =>
            "Coalitions, treaties, and the wording of every message before you send it.",
        Department.Logistics =>
            "Travel times, supply reach, and armies that have outrun their support.",
        Department.StrategicPlanning =>
            "The campaign in the long view: phases, alternatives, and contingencies.",
        _ => string.Empty,
    };

    /// <summary>Departments that only advise and never propose a game-changing order.</summary>
    public static bool CanProposeOrders(this Department department) =>
        department != Department.Intelligence;
}

public enum ConfidenceBand
{
    Low,
    Moderate,
    High,
}

public static class ConfidenceBandInfo
{
    public static string Label(this ConfidenceBand band) => band switch
    {
        ConfidenceBand.Low => "Low",
        ConfidenceBand.Moderate => "Moderate",
        ConfidenceBand.High => "High",
        _ => band.ToString(),
    };

    public static string Detail(this ConfidenceBand band) => band switch
    {
        ConfidenceBand.Low => "The evidence is thin. Treat this as a suggestion to investigate.",
        ConfidenceBand.Moderate => "The evidence supports this, with gaps.",
        ConfidenceBand.High => "The evidence is solid and recent.",
        _ => string.Empty,
    };

    public static ConfidenceBand BandFor(double confidence) => confidence switch
    {
        < 0.4 => ConfidenceBand.Low,
        < 0.7 => ConfidenceBand.Moderate,
        _ => ConfidenceBand.High,
    };
}

public enum OrderStatus
{
    Pending,
    AwaitingInformation,
    Approved,
    InProgress,
    Completed,
    Rejected,
    Failed,
    Expired,
}

/// <summary>Whether an order that was carried out achieved the benefit it promised.</summary>
/// <remarks>
/// This is the Supreme Commander's judgement, recorded on the order itself; it
/// is never an observation and never evidence. Unknown is for a result that
/// could not be told, and counts neither way in the ranking, as does an order
/// with no outcome recorded. Mirrors OrderOutcome in Order.swift.
/// </remarks>
public enum OrderOutcome
{
    Achieved,
    NotAchieved,
    Unknown,
}

public static class OrderOutcomeInfo
{
    public static string Label(this OrderOutcome outcome) => outcome switch
    {
        OrderOutcome.Achieved => "Achieved",
        OrderOutcome.NotAchieved => "Not Achieved",
        OrderOutcome.Unknown => "Unknown",
        _ => outcome.ToString(),
    };
}

public static class OrderStatusInfo
{
    /// <summary>The statuses shown as separate sections in the Order Centre.</summary>
    public static readonly OrderStatus[] InboxSections =
    [
        OrderStatus.Pending,
        OrderStatus.AwaitingInformation,
        OrderStatus.Approved,
        OrderStatus.InProgress,
        OrderStatus.Completed,
        OrderStatus.Rejected,
        OrderStatus.Failed,
        OrderStatus.Expired,
    ];

    public static bool IsOpen(this OrderStatus status) =>
        status is OrderStatus.Pending or OrderStatus.AwaitingInformation
            or OrderStatus.Approved or OrderStatus.InProgress;

    public static bool IsDecided(this OrderStatus status) =>
        status is OrderStatus.Completed or OrderStatus.Rejected
            or OrderStatus.Failed or OrderStatus.Expired;

    public static string Label(this OrderStatus status) => status switch
    {
        OrderStatus.Pending => "Pending",
        OrderStatus.AwaitingInformation => "Awaiting Information",
        OrderStatus.Approved => "Approved",
        OrderStatus.InProgress => "In Progress",
        OrderStatus.Completed => "Completed",
        OrderStatus.Rejected => "Rejected",
        OrderStatus.Failed => "Failed",
        OrderStatus.Expired => "Expired",
        _ => status.ToString(),
    };
}

/// <summary>
/// One step the player performs in the game itself.
/// </summary>
/// <remarks>
/// The app cannot touch the game — the publisher's terms forbid automated access
/// and no desktop or mobile OS lets one app drive another — so an approved order
/// becomes a checklist the player works through, then confirms.
/// </remarks>
public sealed class GuidedStep
{
    public Guid Id { get; set; } = Guid.NewGuid();

    /// <summary>What to do, in the game's own vocabulary.</summary>
    public string Instruction { get; set; } = "";

    /// <summary>Where in the game's interface to do it.</summary>
    public string Location { get; set; } = "";

    /// <summary>What the player should see when it worked.</summary>
    public string ExpectedResult { get; set; } = "";

    public static GuidedStep Create(string instruction, string location, string expectedResult) =>
        new() { Instruction = instruction, Location = location, ExpectedResult = expectedResult };
}

/// <summary>
/// A proposed course of action awaiting the Supreme Commander's decision.
/// </summary>
/// <remarks>
/// Orders are the only thing the cabinet can produce that changes the campaign,
/// and they only change it once the player has approved them. Nothing in this
/// type, or anything that consumes it, can act on its own.
/// </remarks>
public sealed class Order
{
    public Guid Id { get; set; } = Guid.NewGuid();

    /// <summary>
    /// The campaign this order belongs to. Orders are stored per campaign, so
    /// two rounds never see each other's inbox.
    /// </summary>
    [JsonPropertyName("campaignID")]
    public Guid? CampaignId { get; set; }

    /// <summary>
    /// Stable identity for duplicate detection: two orders with the same key
    /// describe the same action against the same target.
    /// </summary>
    public string DedupeKey { get; set; } = "";

    public string Title { get; set; } = "";
    public Department Department { get; set; } = Department.Army;
    public string Objective { get; set; } = "";

    /// <summary>The units, provinces or cities this order touches.</summary>
    public List<string> AffectedTargets { get; set; } = [];

    public Dictionary<ResourceType, double> RequiredResources { get; set; } = [];
    public int EstimatedMinutes { get; set; }
    public string ExpectedBenefit { get; set; } = "";
    public string Risk { get; set; } = "";

    /// <summary>0...1. How sure the proposing general is, given the evidence.</summary>
    public double Confidence { get; set; } = 0.5;

    /// <summary>The reasoning, with the observations it rests on cited by id.</summary>
    public string Reasoning { get; set; } = "";

    /// <summary>Ids of the observations this order depends on.</summary>
    public List<Guid> Evidence { get; set; } = [];

    public OrderStatus Status { get; set; } = OrderStatus.Pending;
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
    public DateTimeOffset? ExpiresAt { get; set; }
    public DateTimeOffset? DecidedAt { get; set; }

    /// <summary>The Supreme Commander's note when modifying or rejecting.</summary>
    public string? CommanderNote { get; set; }

    /// <summary>Steps the player performs in the game, produced when the order is approved.</summary>
    public List<GuidedStep> GuidedSteps { get; set; } = [];

    /// <summary>Set when the player reports the order complete.</summary>
    public DateTimeOffset? CompletedAt { get; set; }

    public string? FailureReason { get; set; }

    /// <summary>
    /// What the Supreme Commander recorded about whether the expected benefit
    /// arrived. Null until recorded.
    /// </summary>
    public OrderOutcome? Outcome { get; set; }

    /// <summary>Whether this order can still be acted on.</summary>
    public bool IsExpired(DateTimeOffset? now = null) =>
        ExpiresAt is { } expiry && (now ?? DateTimeOffset.UtcNow) > expiry;

    /// <summary>Confidence expressed the way a staff officer would: a band, not a decimal.</summary>
    [JsonIgnore]
    public ConfidenceBand ConfidenceBand => ConfidenceBandInfo.BandFor(Confidence);

    [JsonIgnore]
    public string EstimatedDuration
    {
        get
        {
            if (EstimatedMinutes <= 0) return "Immediate";
            var hours = EstimatedMinutes / 60;
            var minutes = EstimatedMinutes % 60;
            if (hours == 0) return $"{minutes}m";
            if (minutes == 0) return $"{hours}h";
            return $"{hours}h {minutes}m";
        }
    }
}
