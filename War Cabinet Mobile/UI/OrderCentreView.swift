import SwiftUI

/// The Order Centre: everything the cabinet has proposed, and everything the
/// Supreme Commander has decided about it.
struct OrderCentreView: View {
    @Bindable var state: CabinetState
    @State private var showingBatchConfirm = false

    private var grouped: [(status: OrderStatus, orders: [Order])] {
        OrderStatus.inboxSections.compactMap { status in
            let matching = state.activeOrders.filter { $0.status == status }
            return matching.isEmpty ? nil : (status, matching)
        }
    }

    private var pendingUnexpired: [Order] {
        let now = Date()
        return state.activeOrders.filter {
            $0.status == .pending && !($0.expiresAt.map { now > $0 } ?? false)
        }
    }

    var body: some View {
        Group {
            if state.activeOrders.isEmpty {
                ScrollView {
                    EmptyState(
                        symbol: "tray",
                        title: "No orders on file",
                        detail: "The cabinet drafts orders when it meets. Nothing here moves a unit until you approve it, and even then it is you who carries it out."
                    )
                    .padding(.horizontal, 16)
                }
                .background(CommandTheme.background)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: CommandTheme.sectionSpacing) {
                        if state.settings.emergencyStopEngaged {
                            emergencyBanner
                        }

                        if !pendingUnexpired.isEmpty {
                            batchBar
                        }

                        ForEach(grouped, id: \.status) { group in
                            SectionHeading(text: "\(group.status.rawValue) · \(group.orders.count)")
                            ForEach(group.orders) { order in
                                NavigationLink {
                                    OrderDetailView(state: state, orderID: order.id)
                                } label: {
                                    OrderCard(order: order)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .background(CommandTheme.background)
            }
        }
        .navigationTitle("Order Centre")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CommandTheme.surface, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            await state.expireStaleOrders()
        }
        .sheet(isPresented: $showingBatchConfirm) {
            BatchApprovalSheet(state: state, orders: pendingUnexpired)
        }
    }

    private var emergencyBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 13))
                .foregroundStyle(CommandTheme.signalRed)
            Text("Emergency stop engaged. No order can be approved until it is released.")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.signalRed)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CommandTheme.signalRed.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(CommandTheme.signalRed.opacity(0.4), lineWidth: 1)
        )
    }

    private var batchBar: some View {
        Button {
            showingBatchConfirm = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                Text("Approve all \(pendingUnexpired.count) pending")
                    .font(.commandTitle(14))
            }
        }
        .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass, filled: false))
        .disabled(state.settings.emergencyStopEngaged)
    }
}

// MARK: - Order card

/// One order in a list: enough to triage, not enough to act on.
struct OrderCard: View {
    var order: Order

    private var statusTint: Color {
        switch order.status {
        case .pending: return CommandTheme.signalAmber
        case .awaitingInformation: return CommandTheme.signalSlate
        case .approved: return CommandTheme.brass
        case .inProgress: return CommandTheme.signalGreen
        case .completed: return CommandTheme.signalGreen
        case .rejected, .failed: return CommandTheme.signalRed
        case .expired: return CommandTheme.inkTertiary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: order.department.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CommandTheme.brassDim)
                    .frame(width: 16)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(order.title)
                        .font(.commandTitle(14))
                        .foregroundStyle(CommandTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Text(order.department.rawValue)
                        .font(.commandMono(10))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }

                Spacer(minLength: 4)

                Text(order.status.rawValue.uppercased())
                    .font(.commandMono(9, weight: .bold))
                    .kerning(0.4)
                    .foregroundStyle(statusTint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(statusTint.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            HStack(spacing: 10) {
                Label(order.confidenceBand.rawValue, systemImage: "chart.bar.fill")
                    .font(.commandMono(10))
                    .foregroundStyle(CommandTheme.inkTertiary)
                if order.estimatedMinutes > 0 {
                    Label(order.estimatedDuration, systemImage: "clock")
                        .font(.commandMono(10))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CommandTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    order.status == .pending ? CommandTheme.brass.opacity(0.35) : CommandTheme.hairline,
                    lineWidth: 1
                )
        )
    }
}

// MARK: - Order detail

/// Everything about one order, and the decisions available on it.
struct OrderDetailView: View {
    @Bindable var state: CabinetState
    var orderID: UUID

    @State private var showingModify = false
    @State private var showingReject = false
    @State private var showingFailure = false
    @State private var checkedSteps: Set<UUID> = []

    private var order: Order? {
        state.activeOrders.first { $0.id == orderID }
    }

    var body: some View {
        Group {
            if let order {
                content(order)
            } else {
                CommandScreen(title: "Order") {
                    Text("This order is no longer on file.")
                        .foregroundStyle(CommandTheme.inkSecondary)
                }
            }
        }
        .navigationTitle("Order")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CommandTheme.surface, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    @ViewBuilder
    private func content(_ order: Order) -> some View {
        CommandScreen(title: order.department.rawValue, subtitle: order.status.rawValue) {
            Panel(title: order.title, overline: order.status.rawValue) {
                Text(order.objective)
                    .font(.system(size: 14))
                    .foregroundStyle(CommandTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Panel(title: "The Cabinet's Case") {
                LabelledRow(label: "Responsible", value: order.department.rawValue)
                if !order.affectedTargets.isEmpty {
                    LabelledRow(label: "Affected", value: order.affectedTargets.joined(separator: ", "))
                }
                if !order.requiredResources.isEmpty {
                    LabelledRow(
                        label: "Resources",
                        value: order.requiredResources
                            .sorted { $0.key.displayName < $1.key.displayName }
                            .map { "\($0.key.abbreviation) \(Int($0.value))" }
                            .joined(separator: " · ")
                    )
                }
                LabelledRow(label: "Duration", value: order.estimatedDuration)
                LabelledRow(label: "Confidence", value: order.confidenceBand.rawValue)
                if let expiry = order.expiresAt, order.status == .pending {
                    LabelledRow(label: "Expires", value: expiry.formatted(date: .abbreviated, time: .shortened))
                }
            }

            Panel(title: "Expected Benefit") {
                Text(order.expectedBenefit.isEmpty ? "Not stated." : order.expectedBenefit)
                    .font(.system(size: 13))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Panel(title: "Risk", status: .caution) {
                Text(order.risk.isEmpty ? "Not stated." : order.risk)
                    .font(.system(size: 13))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Panel(title: "Reasoning") {
                Text(order.reasoning.isEmpty ? "Not stated." : order.reasoning)
                    .font(.system(size: 13))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if order.evidence.isEmpty {
                    Text("No specific observation is cited for this order.")
                        .font(.system(size: 11))
                        .foregroundStyle(CommandTheme.signalAmber)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Rests on \(order.evidence.count) recorded observation\(order.evidence.count == 1 ? "" : "s").")
                        .font(.commandMono(10))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
            }

            if let note = order.commanderNote, !note.isEmpty {
                Panel(title: "Your Note", overline: "Supreme Commander") {
                    Text(note)
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if order.status == .approved || order.status == .inProgress {
                executionPanel(order)
            }

            if order.status == .failed, let reason = order.failureReason {
                Panel(title: "Recorded Failure", status: .critical) {
                    Text(reason)
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if order.status == .approved || order.status == .completed {
                outcomePanel(order)
            }

            decisionButtons(order)
        }
        .sheet(isPresented: $showingModify) {
            ModifyOrderSheet(state: state, order: order)
        }
        .sheet(isPresented: $showingReject) {
            RejectOrderSheet(state: state, order: order)
        }
        .sheet(isPresented: $showingFailure) {
            FailureSheet(state: state, order: order)
        }
    }

    // MARK: Outcome

    /// Records whether the order achieved the benefit it promised.
    ///
    /// This is the Supreme Commander's own judgement, kept on the order. It
    /// is not an observation: recording it changes no intelligence and never
    /// touches the evidence behind the advice.
    private func outcomePanel(_ order: Order) -> some View {
        Panel(title: "Outcome", overline: "Supreme Commander", status: outcomeStatus(order.outcome)) {
            Text("Record whether this order achieved the benefit it promised. This is your judgement, kept on the order — it is not an observation, and an order left without one counts neither way.")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let outcome = order.outcome {
                LabelledRow(label: "Recorded", value: outcome.rawValue)
            }

            VStack(spacing: 9) {
                ForEach(OrderOutcome.allCases) { outcome in
                    Button(outcome.rawValue) {
                        Task { await state.recordOutcome(outcome, for: order.id) }
                    }
                    .buttonStyle(SecondaryButtonStyle(
                        tint: outcome == order.outcome ? CommandTheme.brass : CommandTheme.brassDim
                    ))
                }
            }
        }
    }

    private func outcomeStatus(_ outcome: OrderOutcome?) -> OperationalStatus {
        switch outcome {
        case .achieved: return .sound
        case .notAchieved: return .caution
        case .unknown, nil: return .unknown
        }
    }

    // MARK: Guided execution

    private func executionPanel(_ order: Order) -> some View {
        Panel(title: "Guided Execution", overline: "You carry this out", status: .caution) {
            Text("War Cabinet cannot act in the game. Bytro's terms forbid automated access and iOS does not let one app drive another. Work through these steps yourself, then record the outcome.")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if order.guidedSteps.isEmpty {
                Text("No steps were recorded for this order. Act on the objective above as you see fit.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(order.guidedSteps.enumerated()), id: \.element.id) { index, step in
                    Button {
                        toggle(step.id)
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: checkedSteps.contains(step.id) ? "checkmark.square.fill" : "square")
                                .font(.system(size: 14))
                                .foregroundStyle(checkedSteps.contains(step.id) ? CommandTheme.signalGreen : CommandTheme.inkTertiary)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(index + 1). \(step.instruction)")
                                    .font(.system(size: 13))
                                    .foregroundStyle(CommandTheme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                                Text(step.location)
                                    .font(.commandMono(10))
                                    .foregroundStyle(CommandTheme.brassDim)
                                Text("Expect: \(step.expectedResult)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(CommandTheme.inkTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }

                Divider().overlay(CommandTheme.hairline)

                Button("Open Call of War") {
                    openGame()
                }
                .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
            }

            Divider().overlay(CommandTheme.hairline)

            HStack(spacing: 9) {
                Button("Completed") {
                    Task { await state.markCompleted(order.id) }
                }
                .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalGreen))

                Button("Failed") {
                    showingFailure = true
                }
                .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
            }

            if order.status == .approved {
                Button("Mark as In Progress") {
                    Task { await state.markInProgress(order.id) }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// Opens the game where iOS allows it. Call of War has no registered URL
    /// scheme, so this is best-effort: the app cannot be certain a scheme exists
    /// and does not pretend otherwise.
    private func openGame() {
        let candidates = ["callofwar://", "https://www.callofwar.com/"]
        for candidate in candidates {
            if let url = URL(string: candidate), UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
    }

    private func toggle(_ id: UUID) {
        if checkedSteps.contains(id) {
            checkedSteps.remove(id)
        } else {
            checkedSteps.insert(id)
        }
    }

    // MARK: Decisions

    @ViewBuilder
    private func decisionButtons(_ order: Order) -> some View {
        switch order.status {
        case .pending:
            VStack(spacing: 9) {
                Button("Approve") {
                    Task { await state.approve(order.id) }
                }
                .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalGreen))

                Button("Modify and Approve") {
                    showingModify = true
                }
                .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))

                HStack(spacing: 9) {
                    Button("Defer") {
                        Task { await state.deferOrder(order.id) }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    Button("Reject") {
                        showingReject = true
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
                }

                if order.isExpired() {
                    Text("This order has passed its expiry and can no longer be approved.")
                        .font(.system(size: 11))
                        .foregroundStyle(CommandTheme.signalRed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .disabled(state.settings.emergencyStopEngaged || order.isExpired())

        case .awaitingInformation:
            Button("Return to Pending") {
                Task { await state.deferOrder(order.id) }
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
            .disabled(true)
            .overlay(alignment: .bottom) {
                Text("Re-convene the cabinet once you have the intelligence this order needed.")
                    .font(.system(size: 11))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .padding(.top, 34)
                    .fixedSize(horizontal: false, vertical: true)
            }

        default:
            EmptyView()
        }
    }
}

// MARK: - Shared rows

struct LabelledRow: View {
    var label: String
    var value: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label.uppercased())
                .font(.commandOverline)
                .kerning(0.6)
                .foregroundStyle(CommandTheme.inkTertiary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Sheets

/// Batch approval, itemised.
///
/// Approving everything at once is convenient and dangerous, so the sheet lists
/// every order it will approve and requires an explicit confirmation.
struct BatchApprovalSheet: View {
    @Bindable var state: CabinetState
    var orders: [Order]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("You are approving \(orders.count) order\(orders.count == 1 ? "" : "s"). Each will become a checklist you carry out yourself.")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(orders) { order in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "circle.fill")
                                .font(.system(size: 4))
                                .foregroundStyle(CommandTheme.brassDim)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(order.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(CommandTheme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(order.department.rawValue)
                                    .font(.commandMono(10))
                                    .foregroundStyle(CommandTheme.inkTertiary)
                            }
                        }
                    }

                    Button("Approve All \(orders.count)") {
                        Task {
                            await state.approveAllPending()
                            dismiss()
                        }
                    }
                    .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalGreen))
                    .padding(.top, 8)
                }
                .padding(18)
            }
            .background(CommandTheme.background)
            .navigationTitle("Confirm Approval")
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

/// Modify the objective, note why, and approve the revised order.
struct ModifyOrderSheet: View {
    @Bindable var state: CabinetState
    var order: Order
    @Environment(\.dismiss) private var dismiss

    @State private var objective: String = ""
    @State private var note: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SectionHeading(text: "Objective")
                    TextEditor(text: $objective)
                        .font(.system(size: 14))
                        .foregroundStyle(CommandTheme.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 120)
                        .padding(10)
                        .background(CommandTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                        )

                    SectionHeading(text: "Your note (optional)")
                    TextEditor(text: $note)
                        .font(.system(size: 14))
                        .foregroundStyle(CommandTheme.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 80)
                        .padding(10)
                        .background(CommandTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                        )

                    Button("Save and Approve") {
                        Task {
                            await state.modifyAndApprove(order.id, objective: objective, note: note)
                            dismiss()
                        }
                    }
                    .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalGreen))
                    .disabled(objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(18)
            }
            .background(CommandTheme.background)
            .navigationTitle("Modify Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .toolbarBackground(CommandTheme.surface, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .onAppear {
            objective = order.objective
            note = order.commanderNote ?? ""
        }
    }
}

struct RejectOrderSheet: View {
    @Bindable var state: CabinetState
    var order: Order
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Rejecting keeps the order on file so the cabinet can learn what you will not accept.")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SectionHeading(text: "Reason (optional)")
                    TextEditor(text: $note)
                        .font(.system(size: 14))
                        .foregroundStyle(CommandTheme.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 100)
                        .padding(10)
                        .background(CommandTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                        )

                    Button("Reject Order") {
                        Task {
                            await state.reject(order.id, note: note)
                            dismiss()
                        }
                    }
                    .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalRed))
                }
                .padding(18)
            }
            .background(CommandTheme.background)
            .navigationTitle("Reject")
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

struct FailureSheet: View {
    @Bindable var state: CabinetState
    var order: Order
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Recording what went wrong is what makes the next recommendation better. Be specific: the odds were wrong, the units were not there, the enemy moved first.")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SectionHeading(text: "What happened")
                    TextEditor(text: $reason)
                        .font(.system(size: 14))
                        .foregroundStyle(CommandTheme.ink)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .padding(10)
                        .background(CommandTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                        )

                    Button("Record Failure") {
                        Task {
                            await state.markFailed(order.id, reason: reason)
                            dismiss()
                        }
                    }
                    .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalRed))
                    .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(18)
            }
            .background(CommandTheme.background)
            .navigationTitle("Record Failure")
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
