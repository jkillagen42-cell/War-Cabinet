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

            Button("Edit") {
                editingSide = side
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
        }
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
