import SwiftUI

/// One province, as the round records it: its observed facts, the buildings
/// known in it, the open orders and the latest briefing's findings that name
/// it.
///
/// The dossier is read-only. It is computed only from what the round and
/// orders already hold, changes nothing, and says so plainly where nothing
/// is on file.
struct ProvinceDossierView: View {
    @Bindable var state: CabinetState
    var provinceID: UUID

    private var campaign: Campaign? { state.activeCampaign }
    private var province: ProvinceRecord? {
        campaign?.provinces.first { $0.id == provinceID }
    }

    var body: some View {
        CommandScreen(title: "Province Dossier") {
            if let province {
                let dossier = ProvinceDossier.build(
                    province: province,
                    orders: state.activeOrders,
                    briefing: state.briefing
                )
                headerPanel(dossier)
                buildingsPanel(dossier)
                ordersPanel(dossier)
                findingsPanel(dossier)
            } else {
                EmptyState(
                    symbol: "map",
                    title: "Province not on file",
                    detail: "This province is no longer recorded in the round. Its dossier cannot be shown."
                )
            }
        }
    }

    // MARK: Header

    /// The province's name, its morale figure, terrain and provenance, the
    /// row of three figures, and the observed facts behind them.
    private func headerPanel(_ dossier: ProvinceDossier) -> some View {
        let province = dossier.province
        let status = moraleStatus(province.morale)

        return Panel(title: province.name, overline: "Province", status: status) {
            HStack(alignment: .center, spacing: 10) {
                Text("\(Int(province.morale))%")
                    .font(.commandMono(28, weight: .medium))
                    .foregroundStyle(status.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("MORALE")
                        .font(.commandOverline)
                        .kerning(0.8)
                        .foregroundStyle(CommandTheme.inkTertiary)
                    Text(province.terrain.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CommandTheme.ink)
                }
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    if province.isCapital {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(CommandTheme.brass)
                    }
                    ProvenanceBadge(provenance: province.provenance)
                }
            }

            Divider().overlay(CommandTheme.hairline)

            HStack(alignment: .top, spacing: 12) {
                StatBlock(
                    label: "Buildings",
                    value: "\(dossier.buildings.count)",
                    detail: "known"
                )
                StatBlock(
                    label: "Open Orders",
                    value: "\(dossier.openOrders.count)",
                    detail: "name it"
                )
                if dossier.briefingAt == nil {
                    StatBlock(label: "Findings", value: "—", detail: "no briefing")
                } else {
                    StatBlock(
                        label: "Findings",
                        value: "\(dossier.findings.count)",
                        detail: "name it",
                        status: dossier.findings.isEmpty ? nil : .caution
                    )
                }
            }

            Divider().overlay(CommandTheme.hairline)

            LabelledRow(
                label: "Produces",
                value: province.produces?.displayName ?? "Nothing recorded"
            )
            LabelledRow(
                label: "Confirmed",
                value: province.observedAt.formatted(date: .abbreviated, time: .shortened)
            )
            LabelledRow(
                label: "Source",
                value: province.provenance.label
            )
        }
    }

    // MARK: Buildings

    private func buildingsPanel(_ dossier: ProvinceDossier) -> some View {
        Panel(
            title: "Buildings",
            overline: dossier.buildings.isEmpty ? "None known" : "\(dossier.buildings.count) known"
        ) {
            if dossier.buildings.isEmpty {
                Text("No building has been recorded in this province. That is an absence of observation, not a statement that the province is empty.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(dossier.buildings) { building in
                    HStack(spacing: 8) {
                        Text(building.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CommandTheme.ink)
                        Spacer(minLength: 4)
                        Text("Level \(building.level) of \(building.maxLevel)")
                            .font(.commandMono(10))
                            .foregroundStyle(building.isMaxed ? CommandTheme.signalGreen : CommandTheme.brass)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: Open orders

    private func ordersPanel(_ dossier: ProvinceDossier) -> some View {
        Panel(
            title: "Open Orders",
            overline: dossier.openOrders.isEmpty ? "None name it" : "\(dossier.openOrders.count) name it"
        ) {
            if dossier.openOrders.isEmpty {
                Text("No open order names this province. Pending, approved and in-progress orders are checked; decided orders are not listed here.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(dossier.openOrders) { order in
                    HStack(alignment: .top, spacing: 8) {
                        Text(order.status.rawValue.uppercased())
                            .font(.commandMono(8, weight: .bold))
                            .kerning(0.4)
                            .foregroundStyle(orderStatusTint(order.status))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(orderStatusTint(order.status).opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(order.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(CommandTheme.ink)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(order.department.shortTitle)
                                .font(.commandMono(9))
                                .foregroundStyle(CommandTheme.inkTertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: Findings

    private func findingsPanel(_ dossier: ProvinceDossier) -> some View {
        let status: OperationalStatus
        if dossier.briefingAt == nil {
            status = .unknown
        } else if dossier.findings.isEmpty {
            status = .sound
        } else {
            status = StrategyRules.worst(dossier.findings.map(\.severity))
        }

        return Panel(
            title: "Findings",
            overline: dossier.briefingAt == nil
                ? "Cabinet has not met"
                : "Latest briefing",
            status: status
        ) {
            if let briefingAt = dossier.briefingAt {
                Text("From the briefing of \(briefingAt.formatted(date: .abbreviated, time: .shortened)).")
                    .font(.commandMono(10))
                    .foregroundStyle(CommandTheme.inkTertiary)
            }

            if dossier.briefingAt == nil {
                Text("The cabinet has not met in this session, so there are no findings to show. Convene it from the Supreme Command dashboard.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if dossier.findings.isEmpty {
                Text("No finding in the latest briefing names this province.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(dossier.findings) { finding in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: finding.severity.symbolName)
                            .font(.system(size: 10))
                            .foregroundStyle(finding.severity.color)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(finding.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(CommandTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            Text("\(finding.department.shortTitle) · \(finding.severity.label)")
                                .font(.commandMono(9))
                                .foregroundStyle(CommandTheme.inkTertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: Helpers

    private func moraleStatus(_ morale: Double) -> OperationalStatus {
        if morale < StrategyRules.criticalMorale { return .critical }
        if morale < StrategyRules.watchMorale { return .caution }
        return .sound
    }

    private func orderStatusTint(_ status: OrderStatus) -> Color {
        switch status {
        case .pending: return CommandTheme.signalAmber
        case .awaitingInformation: return CommandTheme.signalSlate
        case .approved: return CommandTheme.brass
        case .inProgress: return CommandTheme.signalGreen
        case .completed: return CommandTheme.signalGreen
        case .rejected, .failed: return CommandTheme.signalRed
        case .expired: return CommandTheme.inkTertiary
        }
    }
}
