import SwiftUI

/// The combat calculator: build two armies, set the ground, and see the odds as
/// a distribution rather than a promise.
struct CombatCalculatorView: View {
    @Bindable var state: CabinetState

    @State private var attacker = Army(name: "Your Army", doctrine: .allies, units: [])
    @State private var defender = Army(name: "Enemy Army", doctrine: .allies, units: [])
    @State private var stance: CombatStance = .mutual
    @State private var result: SimulationResult?
    @State private var isRunning = false
    @State private var iterationsUsed = 0
    @State private var editingSide: Side?

    /// Candidate attacker compositions held for comparison.
    @State private var candidates: [ArmyCandidate] = []
    /// The ranked comparison, when one has been run.
    @State private var comparison: [ComparisonRow] = []
    @State private var isComparing = false
    @State private var comparisonIterations = 0

    enum Side: String, Identifiable {
        case attacker, defender
        var id: String { rawValue }
    }

    var body: some View {
        CommandScreen(title: "Combat Calculator") {
            if let error = state.catalogueError {
                Panel(title: "Catalogue unavailable", status: .critical) {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(CommandTheme.signalRed)
                }
            }

            armyPanel(
                title: "Attacker",
                army: $attacker,
                side: .attacker,
                status: result.map { $0.winProbability >= 0.5 ? .sound : .caution }
            )

            candidatesPanel

            armyPanel(
                title: "Defender",
                army: $defender,
                side: .defender,
                status: nil
            )

            stancePanel
            runButton
            if let result {
                resultPanel(result)
            }
            if candidates.count >= 2 {
                compareButton
            }
            if !comparison.isEmpty {
                comparisonPanel
            }
            disclaimer
        }
        .sheet(item: $editingSide) { side in
            ArmyEditorSheet(
                army: side == .attacker ? $attacker : $defender,
                title: side == .attacker ? "Attacker" : "Defender"
            )
        }
    }

    // MARK: Army panel

    private func armyPanel(title: String, army: Binding<Army>, side: Side, status: OperationalStatus?) -> some View {
        Panel(title: title, overline: army.wrappedValue.doctrine.rawValue, status: status) {
            if army.wrappedValue.units.isEmpty {
                Text("No units. Tap Edit to add formations.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
            } else {
                ForEach(army.wrappedValue.units) { unit in
                    HStack(spacing: 8) {
                        Text(unit.unit)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.ink)
                            .lineLimit(1)
                        Text("L\(unit.level)")
                            .font(.commandMono(10))
                            .foregroundStyle(CommandTheme.brassDim)
                        Spacer()
                        Text("×\(unit.count)")
                            .font(.commandMono(12, weight: .medium))
                            .foregroundStyle(CommandTheme.ink)
                        if unit.healthFraction < 0.99 {
                            Text("\(Int(unit.healthFraction * 100))%")
                                .font(.commandMono(10))
                                .foregroundStyle(CommandTheme.signalAmber)
                        }
                    }
                }
                HStack {
                    Text("\(army.wrappedValue.totalUnits) units")
                        .font(.commandMono(11))
                        .foregroundStyle(CommandTheme.inkTertiary)
                    Spacer()
                    Text(army.wrappedValue.terrain.displayName)
                        .font(.commandMono(11))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
            }

            HStack(spacing: 8) {
                Button("Edit") {
                    editingSide = side
                }
                .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))

                if side == .attacker {
                    Button("Add as Candidate") {
                        addCandidate()
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
                    .disabled(
                        army.wrappedValue.isEmpty
                        || candidates.contains { $0.army.isSameComposition(as: army.wrappedValue) }
                    )
                }
            }
        }
    }

    // MARK: Candidates

    /// Holds the attacker as it stands as the next candidate, named in the
    /// order it was added. The same composition is not held twice.
    private func addCandidate() {
        guard !attacker.isEmpty else { return }
        guard !candidates.contains(where: { $0.army.isSameComposition(as: attacker) }) else { return }
        candidates.append(ArmyCandidate(name: "Candidate \(candidates.count + 1)", army: attacker))
        comparison = []
    }

    private func removeCandidate(_ id: UUID) {
        candidates.removeAll { $0.id == id }
        // The held ranks may no longer describe the candidates, so they are
        // cleared rather than left beside a changed list.
        comparison = []
    }

    private var candidatesPanel: some View {
        Group {
            if !candidates.isEmpty {
                Panel(title: "Candidates", overline: "\(candidates.count) held for comparison") {
                    ForEach(candidates) { candidate in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(CommandTheme.ink)
                                Text(candidate.army.compositionText)
                                    .font(.system(size: 10))
                                    .foregroundStyle(CommandTheme.inkTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Button {
                                removeCandidate(candidate.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(CommandTheme.signalRed.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(candidate.name)")
                        }
                        .padding(.vertical, 3)
                    }

                    Button("Clear Candidates") {
                        candidates = []
                        comparison = []
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
                }
            }
        }
    }

    // MARK: Comparison

    private var compareButton: some View {
        Button {
            compare()
        } label: {
            HStack(spacing: 8) {
                if isComparing {
                    ProgressView().tint(CommandTheme.background).scaleEffect(0.8)
                } else {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 12))
                }
                Text(isComparing ? "Comparing…" : "Compare Candidates")
            }
        }
        .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass))
        .disabled(isComparing || candidates.count < 2 || defender.isEmpty)
    }

    /// Runs the comparison against the same defender, with the same iteration
    /// budget and the same seed for every candidate.
    private func compare() {
        guard candidates.count >= 2, !defender.isEmpty else { return }
        isComparing = true

        let budget = CombatSimulator.iterationBudget(
            requested: state.settings.simulationIterations,
            respectThermalState: state.settings.respectThermalState
        )
        let held = candidates
        let defenderCopy = defender
        let stanceCopy = stance

        Task.detached(priority: .userInitiated) {
            let ranked = CombatSimulator.compareCompositions(
                candidates: held.map(\.army),
                defender: defenderCopy,
                stance: stanceCopy,
                iterations: budget,
                seed: CombatSimulator.comparisonSeed
            )
            let rows = ranked.enumerated().map { index, entry in
                ComparisonRow(
                    rank: index + 1,
                    candidate: held.first { $0.army.isSameComposition(as: entry.army) }
                        ?? ArmyCandidate(name: "Candidate \(index + 1)", army: entry.army),
                    result: entry.result
                )
            }
            await MainActor.run {
                comparison = rows
                comparisonIterations = budget
                isComparing = false
            }
        }
    }

    private var comparisonPanel: some View {
        Panel(title: "Comparison", overline: "Ranked by win probability") {
            ForEach(comparison) { row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("#\(row.rank)")
                            .font(.commandMono(12, weight: .bold))
                            .foregroundStyle(CommandTheme.brassDim)
                        Text(row.candidate.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CommandTheme.ink)
                        Spacer(minLength: 8)
                        Text("\(Int((row.result.winProbability * 100).rounded()))%")
                            .font(.commandMono(16, weight: .medium))
                            .foregroundStyle(statusColor(row.result.winProbability))
                    }

                    ReadinessBar(
                        status: status(row.result.winProbability),
                        value: row.result.winProbability
                    )

                    Text("Loss band \(String(format: "%.0f–%.0f", row.result.attackerLossLow, row.result.attackerLossHigh)) units · surviving \(String(format: "%.1f", row.result.expectedAttackerSurvivors)) units")
                        .font(.commandMono(10))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(row.candidate.army.compositionText)
                        .font(.system(size: 10))
                        .foregroundStyle(CommandTheme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)

                if row.id != comparison.last?.id {
                    Divider().overlay(CommandTheme.hairline)
                }
            }

            Divider().overlay(CommandTheme.hairline)

            Text("\(comparisonIterations) simulations per candidate, each at seed \(CombatSimulator.comparisonSeed). Run the comparison again to reproduce every figure exactly.")
                .font(.system(size: 11))
                .foregroundStyle(CommandTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if comparisonIterations < state.settings.simulationIterations {
                Text("The device is warm, so each candidate ran \(comparisonIterations) times instead of \(state.settings.simulationIterations). The odds are coarser than usual.")
                    .font(.system(size: 11))
                    .foregroundStyle(CommandTheme.signalAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func status(_ winProbability: Double) -> OperationalStatus {
        winProbability >= 0.7 ? .sound : (winProbability >= 0.45 ? .caution : .critical)
    }

    private func statusColor(_ winProbability: Double) -> Color {
        status(winProbability).color
    }

    // MARK: Stance

    private var stancePanel: some View {
        Panel(title: "Engagement", overline: "Combat stance") {
            Picker("Stance", selection: $stance) {
                ForEach(CombatStance.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.segmented)

            Text(stance.detail)
                .font(.system(size: 11))
                .foregroundStyle(CommandTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Run

    private var runButton: some View {
        Button {
            run()
        } label: {
            HStack(spacing: 8) {
                if isRunning {
                    ProgressView().tint(CommandTheme.background).scaleEffect(0.8)
                } else {
                    Image(systemName: "play.fill").font(.system(size: 13))
                }
                Text(isRunning ? "Simulating…" : "Run Simulation")
            }
        }
        .buttonStyle(CommandButtonStyle())
        .disabled(isRunning || attacker.isEmpty || defender.isEmpty)
    }

    private func run() {
        isRunning = true
        let budget = CombatSimulator.iterationBudget(
            requested: state.settings.simulationIterations,
            respectThermalState: state.settings.respectThermalState
        )
        let attackerCopy = attacker
        let defenderCopy = defender
        let stanceCopy = stance

        Task.detached(priority: .userInitiated) {
            let outcome = CombatSimulator.run(
                attacker: attackerCopy,
                defender: defenderCopy,
                stance: stanceCopy,
                iterations: budget
            )
            await MainActor.run {
                result = outcome
                iterationsUsed = budget
                isRunning = false
            }
        }
    }

    // MARK: Result

    private func resultPanel(_ result: SimulationResult) -> some View {
        VStack(spacing: CommandTheme.sectionSpacing) {
            Panel(
                title: result.verdict,
                overline: "Outcome over \(result.iterations) runs",
                status: result.winProbability >= 0.7 ? .sound : (result.winProbability >= 0.45 ? .caution : .critical)
            ) {
                HStack(spacing: 12) {
                    ProbabilityBar(
                        label: "You win",
                        value: result.winProbability,
                        tint: CommandTheme.signalGreen
                    )
                    ProbabilityBar(
                        label: "Enemy wins",
                        value: result.lossProbability,
                        tint: CommandTheme.signalRed
                    )
                    ProbabilityBar(
                        label: "Both lost",
                        value: result.drawProbability,
                        tint: CommandTheme.signalSlate
                    )
                }

                Divider().overlay(CommandTheme.hairline)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    StatBlock(
                        label: "Your losses",
                        value: String(format: "%.0f–%.0f", result.attackerLossLow, result.attackerLossHigh),
                        detail: "units, 80% band"
                    )
                    StatBlock(
                        label: "Your survivors",
                        value: String(format: "%.1f", result.expectedAttackerSurvivors),
                        detail: "units, mean"
                    )
                    StatBlock(
                        label: "Enemy survivors",
                        value: String(format: "%.1f", result.expectedDefenderSurvivors),
                        detail: "units, mean"
                    )
                    StatBlock(
                        label: "Runs",
                        value: "\(result.iterations)",
                        detail: iterationsUsed < state.settings.simulationIterations ? "reduced" : nil
                    )
                }

                Text(result.certaintyNote)
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if iterationsUsed < state.settings.simulationIterations {
                Panel(title: "Reduced Precision", status: .caution) {
                    Text("The device is warm, so the simulation ran \(iterationsUsed) times instead of \(state.settings.simulationIterations). The odds are coarser than usual. Let the phone cool for a tighter figure.")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var disclaimer: some View {
        Text("Combat resolves with a ±20% random roll every round, and the game re-rolls it each time. These figures are a distribution, not a guarantee. Never treat a high probability as a certainty.")
            .font(.system(size: 11))
            .foregroundStyle(CommandTheme.inkTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A candidate attacker composition held by the calculator.
private struct ArmyCandidate: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var army: Army
}

/// One ranked row of a comparison.
private struct ComparisonRow: Identifiable {
    var id = UUID()
    var rank: Int
    var candidate: ArmyCandidate
    var result: SimulationResult
}

private extension Army {
    /// Compact text of this composition, for telling two candidates apart.
    var compositionText: String {
        let units = self.units
            .map { "\($0.unit) L\($0.level) ×\($0.count)" }
            .sorted()
            .joined(separator: ", ")
        return units.isEmpty
            ? "\(doctrine.rawValue) · \(terrain.displayName) · no units"
            : "\(doctrine.rawValue) · \(terrain.displayName) · \(units)"
    }

    /// Whether two armies field the same units, at the same strength, on the
    /// same ground under the same doctrine.
    func isSameComposition(as other: Army) -> Bool {
        func signature(_ army: Army) -> String {
            let units = army.units
                .map { "\($0.unit)|\($0.level)|\($0.count)|\(String(format: "%.2f", $0.healthFraction))" }
                .sorted()
                .joined(separator: ",")
            return "\(army.doctrine.rawValue)|\(army.terrain.rawValue)|\(units)"
        }
        return signature(self) == signature(other)
    }
}

private struct ProbabilityBar: View {
    var label: String
    var value: Double
    var tint: Color

    var body: some View {
        VStack(spacing: 4) {
            Text("\(Int((value * 100).rounded()))%")
                .font(.commandMono(16, weight: .medium))
                .foregroundStyle(tint)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(CommandTheme.surfaceSunken)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(2, geometry.size.width * value))
                }
            }
            .frame(height: 4)
            Text(label.uppercased())
                .font(.commandOverline)
                .kerning(0.4)
                .foregroundStyle(CommandTheme.inkTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Army editor

/// Builds one side of an engagement from the catalogue.
struct ArmyEditorSheet: View {
    @Binding var army: Army
    var title: String
    @Environment(\.dismiss) private var dismiss

    @State private var category: UnitCategory = .infantry
    @State private var selectedUnit: String?
    @State private var level: Int = 1
    @State private var count: Int = 10
    @State private var health: Double = 1.0

    private var catalogue: UnitCatalogue { .shared }

    private var availableUnits: [String] {
        catalogue.unitNames(in: category)
    }

    private var levels: [Int] {
        guard let selectedUnit else { return [1] }
        return catalogue.describedLevels(of: selectedUnit)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Panel(title: "Doctrine") {
                        Picker("Doctrine", selection: $army.doctrine) {
                            ForEach(Doctrine.allCases) { doctrine in
                                Text(doctrine.rawValue).tag(doctrine)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    Panel(title: "Ground") {
                        Picker("Terrain", selection: $army.terrain) {
                            ForEach(Terrain.allCases) { terrain in
                                Text(terrain.displayName).tag(terrain)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(CommandTheme.brass)

                        Toggle("In own core province (+15% attack, +15% protection)", isOn: $army.inCoreProvince)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.inkSecondary)
                            .tint(CommandTheme.brass)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Fortification reduction")
                                    .font(.system(size: 12))
                                    .foregroundStyle(CommandTheme.inkSecondary)
                                Spacer()
                                Text("\(Int(army.fortificationReduction * 100))%")
                                    .font(.commandMono(12))
                                    .foregroundStyle(CommandTheme.brass)
                            }
                            Slider(value: $army.fortificationReduction, in: 0...0.5, step: 0.1)
                                .tint(CommandTheme.brass)
                        }
                    }

                    Panel(title: "Add Units") {
                        Picker("Category", selection: $category) {
                            ForEach(UnitCategory.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(CommandTheme.brass)

                        Picker("Unit", selection: $selectedUnit) {
                            Text("Select…").tag(String?.none)
                            ForEach(availableUnits, id: \.self) { name in
                                Text(name).tag(String?.some(name))
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(CommandTheme.brass)

                        if let selectedUnit, !levels.isEmpty {
                            Picker("Level", selection: $level) {
                                ForEach(levels, id: \.self) { value in
                                    Text("Level \(value)").tag(value)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        Stepper("Count: \(count)", value: $count, in: 1...200)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.inkSecondary)
                            .tint(CommandTheme.brass)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Health")
                                    .font(.system(size: 12))
                                    .foregroundStyle(CommandTheme.inkSecondary)
                                Spacer()
                                Text("\(Int(health * 100))%")
                                    .font(.commandMono(12))
                                    .foregroundStyle(health < 0.5 ? CommandTheme.signalAmber : CommandTheme.brass)
                            }
                            Slider(value: $health, in: 0.2...1.0, step: 0.05)
                                .tint(CommandTheme.brass)
                        }

                        Button("Add to Army") {
                            addUnit()
                        }
                        .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass))
                        .disabled(selectedUnit == nil)
                    }

                    if !army.units.isEmpty {
                        Panel(title: "Order of Battle") {
                            ForEach(army.units) { unit in
                                HStack {
                                    Text("\(unit.unit) L\(unit.level)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(CommandTheme.ink)
                                    Spacer()
                                    Text("×\(unit.count)")
                                        .font(.commandMono(12))
                                        .foregroundStyle(CommandTheme.inkSecondary)
                                    Button {
                                        army.units.removeAll { $0.id == unit.id }
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .font(.system(size: 15))
                                            .foregroundStyle(CommandTheme.signalRed)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(CommandTheme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(CommandTheme.surface, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .onAppear {
            if selectedUnit == nil { selectedUnit = availableUnits.first }
            if let selectedUnit, let first = catalogue.describedLevels(of: selectedUnit).first {
                level = first
            }
        }
        .onChange(of: category) {
            selectedUnit = availableUnits.first
            if let selectedUnit, let first = catalogue.describedLevels(of: selectedUnit).first {
                level = first
            }
        }
        .onChange(of: selectedUnit) {
            if let selectedUnit, let first = catalogue.describedLevels(of: selectedUnit).first {
                level = first
            }
        }
    }

    private func addUnit() {
        guard let selectedUnit else { return }
        // Reject a level the catalogue does not publish rather than silently
        // substituting one, which would give a wrong simulation.
        guard catalogue.resolve(unit: selectedUnit, level: level, doctrine: army.doctrine).record != nil else {
            return
        }
        army.units.append(ArmyUnit(unit: selectedUnit, level: level, count: count, healthFraction: health))
    }
}
