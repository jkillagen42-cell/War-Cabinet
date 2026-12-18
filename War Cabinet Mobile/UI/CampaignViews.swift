import SwiftUI

/// Switching between rounds, and opening new ones.
struct CampaignsView: View {
    @Bindable var state: CabinetState
    @Environment(\.dismiss) private var dismiss

    @State private var showingNew = false
    @State private var pendingDeletion: Campaign?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(state.campaigns) { campaign in
                        campaignRow(campaign)
                    }

                    Button("Open a New Round") {
                        showingNew = true
                    }
                    .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass))
                    .padding(.top, 6)
                }
                .padding(16)
            }
            .background(CommandTheme.background)
            .navigationTitle("Rounds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(CommandTheme.surface, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .sheet(isPresented: $showingNew) {
                NewCampaignSheet(state: state) { dismiss() }
            }
            .alert(
                "Delete this round?",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                )
            ) {
                Button("Delete", role: .destructive) {
                    if let campaign = pendingDeletion {
                        Task { await state.deleteCampaign(campaign.id) }
                    }
                    pendingDeletion = nil
                }
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            } message: {
                Text("Its intelligence, orders and history are removed from this phone. This cannot be undone.")
            }
        }
    }

    private func campaignRow(_ campaign: Campaign) -> some View {
        let isActive = campaign.id == state.activeCampaignID
        return HStack(spacing: 10) {
            Button {
                Task {
                    await state.selectCampaign(campaign.id)
                    dismiss()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(isActive ? CommandTheme.brass : CommandTheme.inkTertiary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(campaign.name)
                            .font(.commandTitle(14))
                            .foregroundStyle(CommandTheme.ink)
                            .lineLimit(1)
                        Text("\(campaign.nation.doctrine.rawValue) · Day \(campaign.nation.dayOfGame) · \(campaign.provinces.count) provinces")
                            .font(.commandMono(10))
                            .foregroundStyle(CommandTheme.inkTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)

            Button {
                pendingDeletion = campaign
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(CommandTheme.signalRed.opacity(0.8))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete \(campaign.name)")
        }
        .padding(12)
        .background(CommandTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isActive ? CommandTheme.brass.opacity(0.5) : CommandTheme.hairline, lineWidth: 1)
        )
    }
}

/// Creating a round from inside the app.
struct NewCampaignSheet: View {
    @Bindable var state: CabinetState
    var onCreated: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var doctrine: Doctrine = .allies

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SectionHeading(text: "Round name")
                    TextField("e.g. Europe 22, round 4", text: $name)
                        .font(.system(size: 15))
                        .foregroundStyle(CommandTheme.ink)
                        .padding(12)
                        .background(CommandTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                        )

                    SectionHeading(text: "Doctrine")
                    Picker("Doctrine", selection: $doctrine) {
                        ForEach(Doctrine.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button("Open Round") {
                        Task {
                            await state.createCampaign(name: name, doctrine: doctrine)
                            dismiss()
                            onCreated()
                        }
                    }
                    .buttonStyle(CommandButtonStyle())
                }
                .padding(16)
            }
            .background(CommandTheme.background)
            .navigationTitle("New Round")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .toolbarBackground(CommandTheme.surface, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

// MARK: - Objectives

/// The Supreme Commander's standing orders, which every general reads before
/// forming a recommendation.
struct ObjectivesView: View {
    @Bindable var state: CabinetState
    @State private var draft = ""

    var body: some View {
        CommandScreen(title: "Objectives") {
            Panel(title: "Standing Objectives", overline: "Supreme Commander") {
                Text("Every department reads these before it advises. Without one, they optimise against each other.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                let objectives = state.activeCampaign?.objectives ?? []
                if objectives.isEmpty {
                    Text("None declared.")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkTertiary)
                } else {
                    ForEach(Array(objectives.enumerated()), id: \.offset) { index, objective in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "flag.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(CommandTheme.brass)
                                .padding(.top, 4)
                            Text(objective)
                                .font(.system(size: 13))
                                .foregroundStyle(CommandTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button {
                                Task { await state.removeObjective(at: index) }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(CommandTheme.inkTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Panel(title: "Declare an Objective") {
                TextField("e.g. Hold the Rhine line until day 30", text: $draft, axis: .vertical)
                    .font(.system(size: 14))
                    .foregroundStyle(CommandTheme.ink)
                    .lineLimit(2...5)
                    .padding(11)
                    .background(CommandTheme.surfaceSunken)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                Button("Add Objective") {
                    Task {
                        await state.addObjective(draft)
                        draft = ""
                    }
                }
                .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass))
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

// MARK: - Reports

/// The campaign in review: timeline, decisions, and what was learned.
struct CampaignReportsView: View {
    @Bindable var state: CabinetState

    private var campaign: Campaign? { state.activeCampaign }

    private var decidedOrders: [Order] {
        state.activeOrders
            .filter(\.status.isDecided)
            .sorted { ($0.decidedAt ?? $0.createdAt) > ($1.decidedAt ?? $1.createdAt) }
    }

    var body: some View {
        CommandScreen(title: "Campaign Reports") {
            if let campaign {
                overviewPanel(campaign)
                threatPanel(campaign)
                decisionsPanel
                timelinePanel(campaign)
            } else {
                Text("No active round.")
                    .foregroundStyle(CommandTheme.inkSecondary)
            }
        }
    }

    private func overviewPanel(_ campaign: Campaign) -> some View {
        Panel(title: campaign.name, overline: "Round", status: state.briefing?.nationalStatus ?? .unknown) {
            LabelledRow(label: "Doctrine", value: campaign.nation.doctrine.rawValue)
            LabelledRow(label: "Day", value: "\(campaign.nation.dayOfGame)")
            LabelledRow(label: "Victory", value: "\(campaign.nation.victoryPoints) VP")
            LabelledRow(label: "Provinces", value: "\(campaign.ownedProvinces.count) held")
            LabelledRow(label: "Units", value: "\(campaign.friendlyUnitCount) in the field")
            if let morale = campaign.averageMorale {
                LabelledRow(label: "Morale", value: "\(Int(morale))% average")
            }
            LabelledRow(
                label: "Orders",
                value: "\(state.activeOrders.count) on file, \(state.activeOrders.filter { $0.status == .pending }.count) pending"
            )
        }
    }

    private func threatPanel(_ campaign: Campaign) -> some View {
        let enemy = campaign.enemyArmies
        let status: OperationalStatus = enemy.isEmpty ? .unknown : .caution

        return Panel(title: "Threat Assessment", overline: "\(enemy.count) enemy formations", status: status) {
            if enemy.isEmpty {
                Text("No enemy formations on file. This is an absence of intelligence, not an absence of enemies.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(enemy) { army in
                    HStack {
                        Text(army.name)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.ink)
                            .lineLimit(1)
                        Spacer()
                        Text("\(army.totalUnits) units")
                            .font(.commandMono(11))
                            .foregroundStyle(CommandTheme.signalAmber)
                    }
                }
            }

            if !campaign.criticalProvinces.isEmpty {
                Divider().overlay(CommandTheme.hairline)
                ForEach(campaign.criticalProvinces.prefix(5)) { province in
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(CommandTheme.signalRed)
                        Text(province.name)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.ink)
                        Spacer()
                        Text("\(Int(province.morale))%")
                            .font(.commandMono(11))
                            .foregroundStyle(CommandTheme.signalRed)
                    }
                }
            }
        }
    }

    private var decisionsPanel: some View {
        Panel(title: "Decisions", overline: "\(decidedOrders.count) recorded") {
            if decidedOrders.isEmpty {
                Text("No decisions yet. Approving or rejecting an order records it here, which is how the cabinet learns what you will and will not accept.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(decidedOrders) { order in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: decisionSymbol(order.status))
                                .font(.system(size: 9))
                                .foregroundStyle(decisionColor(order.status))
                            Text(order.title)
                                .font(.system(size: 12))
                                .foregroundStyle(CommandTheme.ink)
                                .lineLimit(2)
                        }
                        Text("\(order.status.rawValue) · \(order.department.rawValue)")
                            .font(.commandMono(9))
                            .foregroundStyle(CommandTheme.inkTertiary)
                        if let outcome = order.outcome {
                            Text("Outcome: \(outcome.rawValue)")
                                .font(.commandMono(9, weight: .semibold))
                                .foregroundStyle(outcomeColor(outcome))
                        }
                        if let note = order.commanderNote, !note.isEmpty {
                            Text("“\(note)”")
                                .font(.system(size: 10))
                                .foregroundStyle(CommandTheme.inkSecondary)
                                .italic()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func decisionSymbol(_ status: OrderStatus) -> String {
        switch status {
        case .completed: return "checkmark.circle.fill"
        case .rejected: return "xmark.circle.fill"
        case .failed: return "exclamationmark.octagon.fill"
        case .expired: return "clock.badge.xmark"
        default: return "circle.fill"
        }
    }

    private func decisionColor(_ status: OrderStatus) -> Color {
        switch status {
        case .completed: return CommandTheme.signalGreen
        case .rejected, .failed: return CommandTheme.signalRed
        case .expired: return CommandTheme.inkTertiary
        default: return CommandTheme.brass
        }
    }

    private func outcomeColor(_ outcome: OrderOutcome) -> Color {
        switch outcome {
        case .achieved: return CommandTheme.signalGreen
        case .notAchieved: return CommandTheme.signalRed
        case .unknown: return CommandTheme.inkTertiary
        }
    }

    private func timelinePanel(_ campaign: Campaign) -> some View {
        Panel(title: "Timeline", overline: "This round") {
            TimelineRow(
                date: campaign.createdAt,
                text: "Round opened",
                status: .sound
            )
            if let collection = campaign.lastCollection {
                TimelineRow(
                    date: collection.endedAt,
                    text: "Intelligence collected: \(collection.recordsCreated) records from \(collection.framesRead) frames",
                    status: collection.framesUnreadable > 0 ? .caution : .sound
                )
            }
            if let briefing = state.briefing {
                TimelineRow(
                    date: briefing.generatedAt,
                    text: "Cabinet met: \(briefing.findings.count) findings",
                    status: briefing.nationalStatus
                )
            }
            ForEach(decidedOrders.prefix(10)) { order in
                TimelineRow(
                    date: order.decidedAt ?? order.createdAt,
                    text: "\(order.status.rawValue): \(order.title)",
                    status: order.status == .completed ? .sound : (order.status == .rejected ? .caution : .critical)
                )
            }
        }
    }
}

private struct TimelineRow: View {
    var date: Date
    var text: String
    var status: OperationalStatus

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(status.color)
                .frame(width: 5, height: 5)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.commandMono(9))
                    .foregroundStyle(CommandTheme.inkTertiary)
            }
            Spacer(minLength: 0)
        }
    }
}
