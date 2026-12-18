import SwiftUI

/// The cabinet: every department, what it has found, and where it disagrees with
/// its colleagues.
struct CabinetView: View {
    @Bindable var state: CabinetState
    @State private var selectedDepartment: Department = .chiefOfStaff
    @State private var isConvening = false

    var body: some View {
        VStack(spacing: 0) {
            departmentStrip
            Divider().overlay(CommandTheme.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: CommandTheme.sectionSpacing) {
                    if let briefing = state.briefing {
                        if selectedDepartment == .chiefOfStaff {
                            chiefOfStaffContent(briefing)
                        } else {
                            departmentContent(briefing)
                        }
                    } else {
                        EmptyState(
                            symbol: "person.3",
                            title: "The cabinet has not met",
                            detail: "Convene the cabinet to have all eleven departments read your campaign and submit findings.",
                            action: ("Convene the Cabinet", { convene() })
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(CommandTheme.background)
        }
        .background(CommandTheme.background)
        .navigationTitle("Cabinet")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CommandTheme.surface, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    convene()
                } label: {
                    if isConvening {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isConvening)
                .accessibilityLabel("Convene cabinet")
            }
        }
    }

    // MARK: Department strip

    private var departmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(Department.allCases) { department in
                    let status = status(for: department)
                    Button {
                        selectedDepartment = department
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: department.symbolName)
                                .font(.system(size: 10, weight: .semibold))
                            Text(department.shortTitle)
                                .font(.commandMono(11, weight: .semibold))
                            if status != .sound && status != .unknown {
                                Circle()
                                    .fill(status.color)
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .foregroundStyle(selectedDepartment == department ? CommandTheme.background : CommandTheme.inkSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(
                            Capsule().fill(selectedDepartment == department ? CommandTheme.brass : CommandTheme.surfaceRaised)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .background(CommandTheme.background)
    }

    private func status(for department: Department) -> OperationalStatus {
        guard let briefing = state.briefing else { return .unknown }
        let relevant = briefing.findings.filter { $0.department == department }
        guard !relevant.isEmpty else { return .unknown }
        return StrategyRules.worst(relevant.map(\.severity))
    }

    // MARK: Chief of Staff

    @ViewBuilder
    private func chiefOfStaffContent(_ briefing: Briefing) -> some View {
        Panel(title: "Chief of Staff", overline: "Briefing", status: briefing.nationalStatus) {
            Text("Coordinating \(Department.allCases.count - 1) departments. \(briefing.findings.count) findings on file, \(briefing.openFindings.count) requiring attention.")
                .font(.system(size: 13))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if !briefing.priorities.isEmpty {
                Divider().overlay(CommandTheme.hairline)
                SectionHeading(text: "Priority")
                ForEach(Array(briefing.priorities.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1)")
                            .font(.commandMono(12, weight: .bold))
                            .foregroundStyle(CommandTheme.brass)
                            .frame(width: 14, alignment: .leading)
                        Text(line)
                            .font(.system(size: 13))
                            .foregroundStyle(CommandTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        if briefing.conflicts.isEmpty {
            Panel(title: "Cabinet Discipline", overline: "No conflicts") {
                Text("No two departments are proposing incompatible courses of action.")
                    .font(.system(size: 13))
                    .foregroundStyle(CommandTheme.inkSecondary)
            }
        } else {
            ForEach(briefing.conflicts) { conflict in
                Panel(title: conflict.title, overline: "Conflict", status: .caution) {
                    Text(conflict.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 5) {
                        ForEach(conflict.departments) { department in
                            Text(department.shortTitle.uppercased())
                                .font(.commandMono(9, weight: .semibold))
                                .foregroundStyle(CommandTheme.inkTertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(CommandTheme.surfaceSunken)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }

                    Divider().overlay(CommandTheme.hairline)

                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(CommandTheme.signalGreen)
                            .padding(.top, 2)
                        Text(conflict.resolution)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        evidencePanel(briefing)
    }

    // MARK: Department detail

    @ViewBuilder
    private func departmentContent(_ briefing: Briefing) -> some View {
        let department = selectedDepartment
        let findings = briefing.findings.filter { $0.department == department }
        let departmentStatus = status(for: department)

        Panel(title: department.rawValue, overline: "Department", status: departmentStatus) {
            Text(department.remit)
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if findings.isEmpty {
            Panel(title: "No findings") {
                Text("This department has nothing to report from the intelligence on file. That is not the same as a clean bill of health: it may mean it lacks the observations to judge.")
                    .font(.system(size: 13))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            ForEach(findings) { finding in
                Panel(
                    title: finding.title,
                    overline: finding.severity == .sound ? "Report" : finding.severity.label,
                    status: finding.severity
                ) {
                    Text(finding.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Text("Confidence")
                            .font(.commandMono(10))
                            .foregroundStyle(CommandTheme.inkTertiary)
                        Text(finding.confidenceBandLabel)
                            .font(.commandMono(10, weight: .semibold))
                            .foregroundStyle(CommandTheme.brass)
                        Spacer()
                        if let proposal = finding.proposal {
                            NavigationLink {
                                OrderDraftsView(state: state, dedupeKey: proposal.dedupeKey)
                            } label: {
                                Text("Proposal")
                                    .font(.commandMono(10, weight: .semibold))
                                    .foregroundStyle(CommandTheme.brass)
                            }
                        }
                    }
                }
            }
        }
    }

    private func evidencePanel(_ briefing: Briefing) -> some View {
        Panel(title: "Evidence on File", overline: "Provenance") {
            HStack(spacing: 14) {
                EvidenceCount(label: "Observed", value: briefing.evidenceQuality.observed, tint: CommandTheme.signalGreen)
                EvidenceCount(label: "Estimated", value: briefing.evidenceQuality.estimated, tint: CommandTheme.signalAmber)
                EvidenceCount(label: "Unreadable", value: briefing.evidenceQuality.unreadable, tint: CommandTheme.signalRed)
            }
            Text("Observed figures came from your screen or an in-game report. Estimated figures are doctrine-adjusted from the published Allies tables. Unreadable panels are recorded as unreadable and never filled in.")
                .font(.system(size: 11))
                .foregroundStyle(CommandTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func convene() {
        isConvening = true
        Task {
            await state.conveneCabinet()
            try? await Task.sleep(for: .milliseconds(320))
            isConvening = false
        }
    }
}

private struct EvidenceCount: View {
    var label: String
    var value: Int
    var tint: Color

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.commandMono(18, weight: .medium))
                .foregroundStyle(value > 0 ? tint : CommandTheme.inkTertiary)
            Text(label.uppercased())
                .font(.commandOverline)
                .kerning(0.5)
                .foregroundStyle(CommandTheme.inkTertiary)
        }
        .frame(maxWidth: .infinity)
    }
}

private extension Finding {
    var confidenceBandLabel: String {
        switch confidence {
        case ..<0.4: return "Low"
        case ..<0.7: return "Moderate"
        default: return "High"
        }
    }
}

/// Shows the order drafted from one finding, or explains that none was drafted.
///
/// A finding whose proposal duplicates an order already on file correctly
/// produces no new order, and saying so is more useful than an empty screen.
struct OrderDraftsView: View {
    @Bindable var state: CabinetState
    var dedupeKey: String

    private var matching: Order? {
        state.activeOrders.first { $0.dedupeKey == dedupeKey }
    }

    var body: some View {
        CommandScreen(title: "Proposal") {
            if let order = matching {
                NavigationLink {
                    OrderDetailView(state: state, orderID: order.id)
                } label: {
                    OrderCard(order: order)
                }
                .buttonStyle(.plain)
            } else {
                Panel(title: "No order drafted", status: .unknown) {
                    Text("This finding's proposal has not been turned into an order. Either the cabinet has not met since it was raised, or an order for the same action is already in the Order Centre. Convening the cabinet again will not duplicate it.")
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
