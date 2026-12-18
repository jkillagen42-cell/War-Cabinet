import SwiftUI

/// The round at a glance: the decisions taken, how accurate each department
/// has been, the orders still open, the provinces that need attention, and
/// the latest briefing, all in one place.
///
/// The digest is read-only. It has no actions, changes nothing, and reads
/// only what the campaign already holds.
struct CampaignDigestView: View {
    @Bindable var state: CabinetState

    private var campaign: Campaign? { state.activeCampaign }

    var body: some View {
        CommandScreen(title: "Campaign Digest") {
            if let campaign {
                let digest = CampaignDigest.build(
                    campaign: campaign,
                    orders: state.activeOrders,
                    briefing: state.briefing
                )
                headerPanel(campaign, digest)
                accuracyPanel(digest)
                openOrdersPanel(digest)
                provincesPanel(digest)
                briefingPanel(digest)
            } else {
                EmptyState(
                    symbol: "newspaper",
                    title: "No round open",
                    detail: "Open or create a round to see its digest."
                )
            }
        }
    }

    // MARK: Header

    /// The round's name and day, the three figures of decisions taken, and
    /// the line saying when the last collection and briefing were made.
    private func headerPanel(_ campaign: Campaign, _ digest: CampaignDigest) -> some View {
        Panel(title: campaign.name, overline: "Day \(campaign.nation.dayOfGame)") {
            HStack(alignment: .top, spacing: 12) {
                StatBlock(
                    label: "Approved",
                    value: "\(digest.approved)",
                    status: digest.approved > 0 ? .sound : nil
                )
                StatBlock(
                    label: "Rejected",
                    value: "\(digest.rejected)",
                    status: digest.rejected > 0 ? .caution : nil
                )
                StatBlock(
                    label: "Failed",
                    value: "\(digest.failed)",
                    status: digest.failed > 0 ? .critical : nil
                )
            }

            Divider().overlay(CommandTheme.hairline)

            Text(freshnessLine(digest))
                .font(.commandMono(10))
                .foregroundStyle(CommandTheme.inkTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Department accuracy

    private func accuracyPanel(_ digest: CampaignDigest) -> some View {
        Panel(
            title: "Department Accuracy",
            overline: digest.departments.isEmpty
                ? "No decisions on file"
                : "\(digest.departments.count) ranked by decisions taken"
        ) {
            if digest.departments.isEmpty {
                Text("No decision has been taken on an order yet. Approving, rejecting or failing an order records it against its department.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(digest.departments.enumerated()), id: \.element.id) { index, entry in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text("\(index + 1)")
                                .font(.commandMono(10, weight: .bold))
                                .foregroundStyle(CommandTheme.brassDim)
                                .frame(width: 14, alignment: .leading)
                            Text(entry.department.rawValue)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(CommandTheme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(entry.approved)/\(entry.total)")
                                .font(.commandMono(9))
                                .foregroundStyle(CommandTheme.inkTertiary)
                            Text("\(Int((entry.accuracy * 100).rounded()))%")
                                .font(.commandMono(11, weight: .semibold))
                                .foregroundStyle(entry.status.color)
                                .frame(width: 40, alignment: .trailing)
                        }
                        ReadinessBar(status: entry.status, value: entry.accuracy)
                            .padding(.leading, 22)
                    }
                    .padding(.vertical, 3)
                }

                Divider().overlay(CommandTheme.hairline)

                Text("Accuracy is the share of a department's decided orders that were approved. Rejected and failed orders count against it; pending and expired ones count neither way.")
                    .font(.system(size: 11))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Open orders

    private func openOrdersPanel(_ digest: CampaignDigest) -> some View {
        Panel(
            title: "Open Orders",
            overline: digest.openOrders.isEmpty ? "None open" : "\(digest.openOrders.count) still open"
        ) {
            if digest.openOrders.isEmpty {
                Text("No order is still open. Pending ones are drafted when the cabinet meets; approved ones are carried out in the game.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(digest.openOrders) { order in
                    HStack(alignment: .top, spacing: 8) {
                        Text(order.status.rawValue.uppercased())
                            .font(.commandMono(8, weight: .bold))
                            .kerning(0.4)
                            .foregroundStyle(statusTint(order.status))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(statusTint(order.status).opacity(0.12))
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

    // MARK: Provinces

    private func provincesPanel(_ digest: CampaignDigest) -> some View {
        let worst = digest.provincesNeedingAttention.first.map(\.morale)
        let status: OperationalStatus
        if worst == nil {
            status = .unknown
        } else if let worst, worst < StrategyRules.criticalMorale {
            status = .critical
        } else {
            status = .caution
        }

        return Panel(
            title: "Provinces Needing Attention",
            overline: digest.provincesNeedingAttention.isEmpty
                ? "None below \(Int(StrategyRules.watchMorale))% morale"
                : "\(digest.provincesNeedingAttention.count) below \(Int(StrategyRules.watchMorale))% morale",
            status: status
        ) {
            if digest.provincesNeedingAttention.isEmpty {
                Text("No owned province is below the morale watch line. Provinces you do not hold are not judged here.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(digest.provincesNeedingAttention) { province in
                    HStack(spacing: 8) {
                        Image(systemName: province.morale < StrategyRules.criticalMorale
                              ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(moraleTint(province.morale))
                        Text(province.name)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(Int(province.morale))%")
                            .font(.commandMono(11, weight: .semibold))
                            .foregroundStyle(moraleTint(province.morale))
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: Latest briefing

    private func briefingPanel(_ digest: CampaignDigest) -> some View {
        Panel(
            title: "Latest Briefing",
            overline: digest.briefing.map { relativeTime($0.generatedAt) } ?? "None",
            status: digest.briefing?.nationalStatus ?? .unknown
        ) {
            if let briefing = digest.briefing {
                HStack(alignment: .top, spacing: 12) {
                    StatBlock(label: "Findings", value: "\(briefing.findings.count)", detail: "on file")
                    StatBlock(
                        label: "Attention",
                        value: "\(briefing.openFindings.count)",
                        detail: "above advisory",
                        status: briefing.openFindings.isEmpty ? .sound : .caution
                    )
                    StatBlock(
                        label: "Conflicts",
                        value: "\(briefing.conflicts.count)",
                        status: briefing.conflicts.isEmpty ? nil : .caution
                    )
                }

                if !briefing.priorities.isEmpty {
                    Divider().overlay(CommandTheme.hairline)
                    ForEach(Array(briefing.priorities.prefix(3).enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(index + 1)")
                                .font(.commandMono(11, weight: .bold))
                                .foregroundStyle(CommandTheme.brass)
                                .frame(width: 12, alignment: .leading)
                            Text(line)
                                .font(.system(size: 12))
                                .foregroundStyle(CommandTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Text("The cabinet has not met in this session. Convene it from the Supreme Command dashboard to produce a briefing.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Helpers

    private func freshnessLine(_ digest: CampaignDigest) -> String {
        let collection = digest.lastCollection.map { "Last collection \(relativeTime($0))" }
            ?? "No collection on file"
        let briefing = digest.lastBriefing.map { "last briefing \(relativeTime($0))" }
            ?? "no briefing yet"
        return "\(collection) · \(briefing)"
    }

    private func statusTint(_ status: OrderStatus) -> Color {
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

    private func moraleTint(_ morale: Double) -> Color {
        if morale < StrategyRules.criticalMorale { return CommandTheme.signalRed }
        if morale < StrategyRules.watchMorale { return CommandTheme.signalAmber }
        return CommandTheme.signalGreen
    }

    private func relativeTime(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }
}
