import SwiftUI

/// The Supreme Commander's dashboard: national status, the cabinet at a glance,
/// and the way in to everything else.
struct SupremeCommandView: View {
    @Bindable var state: CabinetState

    @State private var isConvening = false
    @State private var showingSettings = false
    @State private var showingCampaigns = false

    private var campaign: Campaign? { state.activeCampaign }

    var body: some View {
        CommandScreen(title: "Supreme Command") {
            campaignSwitcher
            nationalStatus
            if let briefing = state.briefing ?? nil {
                briefingPanel(briefing)
            }
            collectButton
            cabinetOverview
            quickLinks
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(state: state)
        }
        .sheet(isPresented: $showingCampaigns) {
            CampaignsView(state: state)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                }
                .accessibilityLabel("Settings")
            }
        }
    }

    // MARK: Campaign switcher

    private var campaignSwitcher: some View {
        Button {
            showingCampaigns = true
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ACTIVE ROUND")
                        .font(.commandOverline)
                        .kerning(1.2)
                        .foregroundStyle(CommandTheme.brassDim)
                    Text(campaign?.name ?? "No round")
                        .font(.commandTitle(16))
                        .foregroundStyle(CommandTheme.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let nation = campaign?.nation {
                    Text(nation.doctrine.shortName)
                        .font(.commandMono(11, weight: .semibold))
                        .foregroundStyle(CommandTheme.brass)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(CommandTheme.brass.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CommandTheme.inkTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(CommandTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: CommandTheme.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CommandTheme.cardRadius, style: .continuous)
                    .strokeBorder(CommandTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: National status

    private var nationalStatus: some View {
        Panel(
            title: "National Status",
            overline: "Day \(campaign?.nation.dayOfGame ?? 1)",
            status: state.briefing?.nationalStatus ?? .unknown
        ) {
            let campaign = campaign
            let provinces = campaign?.ownedProvinces.count ?? 0
            let armies = campaign?.friendlyUnitCount ?? 0
            let morale = campaign?.averageMorale

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                StatBlock(
                    label: "Provinces",
                    value: provinces > 0 ? "\(provinces)" : "—",
                    detail: provinces > 0 ? "held" : nil
                )
                StatBlock(
                    label: "Units",
                    value: armies > 0 ? "\(armies)" : "—",
                    detail: armies > 0 ? "in the field" : nil
                )
                StatBlock(
                    label: "Morale",
                    value: morale.map { "\(Int($0))%" } ?? "—",
                    status: morale.map {
                        $0 < StrategyRules.criticalMorale ? .critical
                        : ($0 < StrategyRules.watchMorale ? .caution : .sound)
                    }
                )
                StatBlock(
                    label: "Victory",
                    value: campaign.map { "\($0.nation.victoryPoints)" } ?? "—",
                    detail: "VP"
                )
            }

            if provinces == 0 && armies == 0 {
                Divider().overlay(CommandTheme.hairline)
                Text("No observations yet. Collect intelligence, or enter your situation under Intelligence → Manual Entry.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let critical = campaign?.criticalProvinces, !critical.isEmpty {
                Divider().overlay(CommandTheme.hairline)
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.signalRed)
                    Text("\(critical.count) province\(critical.count == 1 ? "" : "s") below \(Int(StrategyRules.criticalMorale))% morale: \(critical.prefix(3).map(\.name).joined(separator: ", "))")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.signalRed)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Briefing

    private func briefingPanel(_ briefing: Briefing) -> some View {
        Panel(title: "Chief of Staff", overline: "Latest briefing", status: briefing.nationalStatus) {
            if briefing.priorities.isEmpty {
                Text("Nothing to report.")
                    .font(.system(size: 13))
                    .foregroundStyle(CommandTheme.inkSecondary)
            } else {
                ForEach(Array(briefing.priorities.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1).")
                            .font(.commandMono(12, weight: .semibold))
                            .foregroundStyle(CommandTheme.brassDim)
                        Text(line)
                            .font(.system(size: 13))
                            .foregroundStyle(CommandTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !briefing.conflicts.isEmpty {
                Divider().overlay(CommandTheme.hairline)
                HStack(spacing: 7) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11))
                        .foregroundStyle(CommandTheme.signalAmber)
                    Text("\(briefing.conflicts.count) departmental conflict\(briefing.conflicts.count == 1 ? "" : "s") resolved in the cabinet meeting.")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.signalAmber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider().overlay(CommandTheme.hairline)

            HStack {
                Text(briefing.evidenceQuality.summary)
                    .font(.commandMono(11))
                    .foregroundStyle(CommandTheme.inkTertiary)
                Spacer()
                Text(relativeTime(briefing.generatedAt))
                    .font(.commandMono(11))
                    .foregroundStyle(CommandTheme.inkTertiary)
            }
        }
    }

    // MARK: Collect

    private var collectButton: some View {
        VStack(spacing: 8) {
            NavigationLink {
                CollectIntelligenceView(state: state)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 17, weight: .semibold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Collect All Intelligence")
                            .font(.commandTitle(16))
                        Text("Screenshots, or live screen capture")
                            .font(.system(size: 11))
                            .foregroundStyle(CommandTheme.background.opacity(0.7))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CommandTheme.background.opacity(0.6))
                }
                .foregroundStyle(CommandTheme.background)
                .padding(.horizontal, 16)
                .frame(minHeight: 58)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(CommandTheme.brass)
                )
            }
            .buttonStyle(.plain)

            if let last = campaign?.lastCollection {
                Text("Last collection \(relativeTime(last.endedAt)) · \(last.recordsCreated) new, \(last.recordsUpdated) updated, \(last.framesUnreadable) unreadable")
                    .font(.commandMono(10))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Convene

    private var cabinetOverview: some View {
        Panel(title: "Cabinet", overline: "\(Department.allCases.count) departments") {
            Button {
                convene()
            } label: {
                HStack(spacing: 8) {
                    if isConvening {
                        ProgressView()
                            .tint(CommandTheme.background)
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: "person.3.fill")
                            .font(.system(size: 14))
                    }
                    Text(isConvening ? "Cabinet in session…" : "Convene the Cabinet")
                }
            }
            .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass, filled: true))
            .disabled(isConvening)

            Text(state.settings.emergencyStopEngaged
                 ? "Emergency stop is engaged. The cabinet will advise but propose no orders."
                 : "The cabinet reads your campaign and submits orders. It cannot move a unit or spend a resource.")
                .font(.system(size: 11))
                .foregroundStyle(state.settings.emergencyStopEngaged ? CommandTheme.signalRed : CommandTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func convene() {
        isConvening = true
        Task {
            await state.conveneCabinet()
            // The cabinet is fast, but it should not feel instant: a brief pause
            // makes the result read as work done rather than a screen redraw.
            try? await Task.sleep(for: .milliseconds(320))
            isConvening = false
        }
    }

    // MARK: Quick links

    private var quickLinks: some View {
        VStack(spacing: 10) {
            SectionHeading(text: "Standing objectives")
            NavigationLink {
                ObjectivesView(state: state)
            } label: {
                HStack {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.brass)
                    Text(campaign?.objectives.first ?? "No objective declared")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.ink)
                        .lineLimit(1)
                    Spacer()
                    if let count = campaign?.objectives.count, count > 1 {
                        Text("+\(count - 1)")
                            .font(.commandMono(11))
                            .foregroundStyle(CommandTheme.inkTertiary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
                .padding(13)
                .background(CommandTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            SectionHeading(text: "Reports")
            NavigationLink {
                CampaignReportsView(state: state)
            } label: {
                HStack {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.brass)
                    Text("Campaign reports and timeline")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.ink)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
                .padding(13)
                .background(CommandTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                CampaignDigestView(state: state)
            } label: {
                HStack {
                    Image(systemName: "newspaper.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.brass)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Campaign digest")
                            .font(.system(size: 13))
                            .foregroundStyle(CommandTheme.ink)
                        Text("Decisions, accuracy, open orders and briefing at a glance")
                            .font(.system(size: 11))
                            .foregroundStyle(CommandTheme.inkTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
                .padding(13)
                .background(CommandTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Helpers

    private func relativeTime(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }
}
