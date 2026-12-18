namespace WarCabinet.Core;

/// <summary>
/// One province, as the round records it: its observed facts, the buildings
/// known in it, the open orders that name it, and the findings from the
/// latest briefing that name it.
/// </summary>
/// <remarks>
/// The dossier is read-only: it is computed from the province record, the
/// open orders and the latest briefing already on hand, changes nothing,
/// and invents nothing. Where the round holds nothing on a province, the
/// dossier says so. Mirrors ProvinceDossier in ProvinceDossier.swift.
/// </remarks>
public sealed class ProvinceDossier
{
    public ProvinceRecord Province { get; set; } = new();

    /// <summary>The buildings known in the province, as the record holds them.</summary>
    public List<BuildingRecord> Buildings { get; set; } = [];

    /// <summary>Open orders that name the province, in the Order Centre's order.</summary>
    public List<Order> OpenOrders { get; set; } = [];

    /// <summary>Findings from the latest briefing that name the province.</summary>
    public List<Finding> Findings { get; set; } = [];

    /// <summary>When the latest briefing was made, when the cabinet has met.</summary>
    public DateTimeOffset? BriefingAt { get; set; }

    /// <summary>
    /// The dossier for one province, read from the province record, the
    /// orders and the latest briefing already on hand.
    /// </summary>
    /// <remarks>
    /// An order names the province when it is open and its title, objective
    /// or affected targets name the province. A finding names it when it
    /// cites the province as evidence or its title or detail names it.
    /// </remarks>
    public static ProvinceDossier Build(
        ProvinceRecord province,
        IReadOnlyList<Order> orders,
        Briefing? briefing = null)
    {
        var name = province.Name.ToLowerInvariant();

        var namedOrders = orders.Where(order =>
        {
            if (!order.Status.IsOpen()) return false;
            if (order.AffectedTargets.Any(target => string.Equals(target, name, StringComparison.OrdinalIgnoreCase)))
                return true;
            return order.Title.ToLowerInvariant().Contains(name, StringComparison.Ordinal)
                || order.Objective.ToLowerInvariant().Contains(name, StringComparison.Ordinal);
        }).ToList();

        var namedFindings = briefing?.Findings.Where(finding =>
            finding.Evidence.Contains(province.Id)
            || finding.Title.ToLowerInvariant().Contains(name, StringComparison.Ordinal)
            || finding.Detail.ToLowerInvariant().Contains(name, StringComparison.Ordinal)).ToList() ?? [];

        return new ProvinceDossier
        {
            Province = province,
            Buildings = province.Buildings,
            OpenOrders = namedOrders,
            Findings = namedFindings,
            BriefingAt = briefing?.GeneratedAt,
        };
    }
}
