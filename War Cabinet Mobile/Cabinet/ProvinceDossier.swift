import Foundation

/// One province, as the round records it: its observed facts, the buildings
/// known in it, the open orders that name it, and the findings from the
/// latest briefing that name it.
///
/// The dossier is read-only: it is computed from the province record, the
/// open orders and the latest briefing already on hand, changes nothing,
/// and invents nothing. Where the round holds nothing on a province, the
/// dossier says so.
struct ProvinceDossier {
    var province: ProvinceRecord

    /// The buildings known in the province, as the record holds them.
    var buildings: [BuildingRecord]

    /// Open orders that name the province, in the order the Order Centre
    /// holds them.
    var openOrders: [Order]

    /// Findings from the latest briefing that name the province, in the
    /// order the briefing holds them.
    var findings: [Finding]

    /// When the latest briefing was made, when the cabinet has met.
    var briefingAt: Date?

    /// The dossier for one province, read from the province record, the
    /// orders and the latest briefing already on hand.
    ///
    /// An order names the province when it is open and its title, objective
    /// or affected targets name the province. A finding names it when it
    /// cites the province as evidence or its title or detail names it.
    static func build(province: ProvinceRecord,
                      orders: [Order],
                      briefing: Briefing?) -> ProvinceDossier {
        let name = province.name.lowercased()

        let namedOrders = orders.filter { order in
            guard order.status.isOpen else { return false }
            if order.affectedTargets.contains(where: { $0.lowercased() == name }) { return true }
            return order.title.lowercased().contains(name)
                || order.objective.lowercased().contains(name)
        }

        let namedFindings = briefing?.findings.filter { finding in
            finding.evidence.contains(province.id)
                || finding.title.lowercased().contains(name)
                || finding.detail.lowercased().contains(name)
        } ?? []

        return ProvinceDossier(
            province: province,
            buildings: province.buildings,
            openOrders: namedOrders,
            findings: namedFindings,
            briefingAt: briefing?.generatedAt
        )
    }
}
