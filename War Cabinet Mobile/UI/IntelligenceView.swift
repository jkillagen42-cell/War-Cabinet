import SwiftUI

/// The intelligence picture: what is on file, how it was obtained, and a way in
/// for the player to enter their situation by hand.
struct IntelligenceView: View {
    @Bindable var state: CabinetState
    @State private var showingManualEntry = false

    private var campaign: Campaign? { state.activeCampaign }

    var body: some View {
        CommandScreen(title: "Intelligence") {
            summaryPanel
            if let campaign, !campaign.provinces.isEmpty {
                provincesPanel(campaign)
            }
            if let campaign, !campaign.armies.isEmpty {
                armiesPanel(campaign)
            }
            if let campaign, !campaign.market.isEmpty {
                marketPanel(campaign)
            }
            if let campaign, !campaign.intel.isEmpty {
                intelPanel(campaign)
            }
            if let campaign, campaign.economy.provenance.isUsable {
                economyPanel(campaign)
            }
            if let campaign, !campaign.research.isEmpty {
                researchPanel(campaign)
            }
            if let campaign, !campaign.diplomacy.isEmpty {
                diplomacyPanel(campaign)
            }
            actionsPanel
        }
        .sheet(isPresented: $showingManualEntry) {
            ManualIntelligenceSheet(state: state)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingManualEntry = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("Enter intelligence manually")
            }
        }
    }

    // MARK: Summary

    private var summaryPanel: some View {
        let campaign = campaign
        let provinces = campaign?.provinces.count ?? 0
        let armies = campaign?.armies.count ?? 0
        let intel = campaign?.intel.count ?? 0
        let fresh = campaign?.lastCollection.map {
            StrategyRules.isFresh($0.endedAt) ? "Current" : "Stale"
        } ?? "None"

        return Panel(
            title: "Picture",
            overline: "As of now",
            status: fresh == "Current" ? .sound : (fresh == "None" ? .unknown : .caution)
        ) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                StatBlock(label: "Provinces", value: "\(provinces)")
                StatBlock(label: "Armies", value: "\(armies)")
                StatBlock(label: "Reports", value: "\(intel)")
                StatBlock(
                    label: "Freshness",
                    value: fresh,
                    status: fresh == "Stale" ? .caution : (fresh == "Current" ? .sound : .unknown)
                )
            }

            if provinces == 0 && armies == 0 && (campaign?.market.isEmpty ?? true) {
                Text("Nothing on file. The cabinet can advise on your situation only once it knows what that situation is — collect screenshots, or enter the essentials by hand.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Provinces

    private func provincesPanel(_ campaign: Campaign) -> some View {
        Panel(title: "Provinces", overline: "\(campaign.provinces.count) on file") {
            ForEach(campaign.provinces) { province in
                NavigationLink {
                    ProvinceDossierView(state: state, provinceID: province.id)
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(province.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(CommandTheme.ink)
                                if province.isCapital {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 8))
                                        .foregroundStyle(CommandTheme.brass)
                                }
                                ProvenanceBadge(provenance: province.provenance)
                            }
                            Text("\(province.terrain.displayName) · \(Int(province.morale))% morale\(province.produces.map { " · \($0.displayName)" } ?? "")")
                                .font(.commandMono(10))
                                .foregroundStyle(CommandTheme.inkTertiary)
                        }
                        Spacer(minLength: 0)
                        Circle()
                            .fill(moraleStatus(province.morale).color)
                            .frame(width: 7, height: 7)
                            .padding(.top, 5)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CommandTheme.inkTertiary)
                            .padding(.top, 3)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(province.name), province dossier")
            }

            Button("Clear Province Records") {
                Task { await state.replaceProvinces([]) }
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
        }
    }

    private func moraleStatus(_ morale: Double) -> OperationalStatus {
        if morale < StrategyRules.criticalMorale { return .critical }
        if morale < StrategyRules.watchMorale { return .caution }
        return .sound
    }

    // MARK: Armies

    private func armiesPanel(_ campaign: Campaign) -> some View {
        Panel(title: "Armies", overline: "\(campaign.armies.count) on file") {
            ForEach(campaign.armies) { army in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(army.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CommandTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(army.totalUnits)")
                            .font(.commandMono(12, weight: .medium))
                            .foregroundStyle(CommandTheme.brass)
                        Text("units")
                            .font(.commandMono(9))
                            .foregroundStyle(CommandTheme.inkTertiary)
                    }
                    if !army.units.isEmpty {
                        Text(army.units.map { "\($0.unit) ×\($0.count)" }.joined(separator: ", "))
                            .font(.system(size: 10))
                            .foregroundStyle(CommandTheme.inkTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 3)
            }

            Button("Clear Army Records") {
                Task { await state.replaceArmies([]) }
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
        }
    }

    // MARK: Intel

    private func intelPanel(_ campaign: Campaign) -> some View {
        Panel(title: "Reports", overline: "\(campaign.intel.count) on file") {
            ForEach(campaign.intel) { report in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: report.isConfirmed ? "checkmark.seal.fill" : "questionmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(report.isConfirmed ? CommandTheme.signalGreen : CommandTheme.signalAmber)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.subject)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CommandTheme.ink)
                        Text(report.summary)
                            .font(.system(size: 11))
                            .foregroundStyle(CommandTheme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(report.source.rawValue) · \(report.isConfirmed ? "confirmed" : "inference")")
                            .font(.commandMono(9))
                            .foregroundStyle(CommandTheme.inkTertiary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
            }
        }
    }

    // MARK: Economy

    private func economyPanel(_ campaign: Campaign) -> some View {
        Panel(
            title: "Resources",
            overline: "Observed",
            status: .sound
        ) {
            ForEach(ResourceType.stockpiled, id: \.self) { resource in
                HStack {
                    Image(systemName: resource.symbolName)
                        .font(.system(size: 10))
                        .foregroundStyle(CommandTheme.brassDim)
                        .frame(width: 14)
                    Text(resource.displayName)
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkSecondary)
                    Spacer()
                    Text(campaign.economy.stock(resource).map { format($0) } ?? "—")
                        .font(.commandMono(12, weight: .medium))
                        .foregroundStyle(CommandTheme.ink)
                    if let income = campaign.economy.income(resource) {
                        Text("(\(income >= 0 ? "+" : "")\(format(income))/h)")
                            .font(.commandMono(10))
                            .foregroundStyle(income >= 0 ? CommandTheme.signalGreen : CommandTheme.signalRed)
                    }
                }
            }
        }
    }

    private func format(_ value: Double) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fk", value / 1_000) }
        return String(format: "%.0f", value)
    }

    private func researchPanel(_ campaign: Campaign) -> some View {
        Panel(title: "Research Tree", overline: "\(campaign.research.count) entries on file") {
            ForEach(campaign.research.sorted {
                if $0.dayOfAvailability != $1.dayOfAvailability {
                    return $0.dayOfAvailability < $1.dayOfAvailability
                }
                return $0.unit < $1.unit
            }) { entry in
                HStack(alignment: .top, spacing: 9) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("\(entry.unit) L\(entry.level)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CommandTheme.ink)
                            ProvenanceBadge(provenance: entry.provenance)
                        }
                        Text("Available day \(entry.dayOfAvailability) · \(costLine(entry.cost))")
                            .font(.commandMono(10))
                            .foregroundStyle(CommandTheme.inkTertiary)
                    }
                    Spacer(minLength: 0)
                    Text("D\(entry.dayOfAvailability)")
                        .font(.commandMono(11))
                        .foregroundStyle(CommandTheme.brass)
                        .padding(.top, 4)
                }
                .padding(.vertical, 3)
            }

            Button("Clear Research Records") {
                Task { await state.setResearch([]) }
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
        }
    }

    private func diplomacyPanel(_ campaign: Campaign) -> some View {
        Panel(title: "Diplomacy", overline: "\(campaign.diplomacy.count) nations on file") {
            ForEach(campaign.diplomacy.sorted { $0.nation < $1.nation }) { entry in
                HStack(spacing: 9) {
                    Text(entry.nation)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CommandTheme.ink)
                    ProvenanceBadge(provenance: entry.provenance)
                    Spacer(minLength: 0)
                    Text(entry.relation.rawValue.uppercased())
                        .font(.commandMono(10, weight: .semibold))
                        .foregroundStyle(entry.relation.status.color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(entry.relation.status.color.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .padding(.vertical, 3)
            }

            Button("Clear Diplomacy Records") {
                Task { await state.setDiplomacy([]) }
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
        }
    }

    private func costLine(_ cost: [ResourceType: Double]) -> String {
        cost.sorted { $0.key.displayName < $1.key.displayName }
            .map { "\($0.key.displayName) \(Int($0.value))" }
            .joined(separator: ", ")
    }

    // MARK: Market

    private func marketPanel(_ campaign: Campaign) -> some View {
        let offers = campaign.market.sorted {
            if $0.resource != $1.resource { return $0.resource.displayName < $1.resource.displayName }
            return $0.direction.rawValue < $1.direction.rawValue
        }

        return Panel(
            title: "Market",
            overline: "\(offers.count) offer\(offers.count == 1 ? "" : "s") on file"
        ) {
            ForEach(offers) { offer in
                HStack(alignment: .top, spacing: 9) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("\(offer.direction.rawValue) \(offer.resource.displayName)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CommandTheme.ink)
                            ProvenanceBadge(provenance: offer.provenance)
                        }
                        Text("\(format(offer.quantity)) for \(format(offer.price))")
                            .font(.commandMono(10))
                            .foregroundStyle(CommandTheme.inkTertiary)
                    }
                    Spacer(minLength: 0)
                    Text(offer.direction.rawValue.uppercased())
                        .font(.commandMono(10, weight: .semibold))
                        .foregroundStyle(marketStatus(offer.direction))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(marketStatus(offer.direction).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .padding(.vertical, 3)
            }

            Button("Clear Market Offers") {
                Task { await state.setMarket([]) }
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.signalRed))
        }
    }

    private func marketStatus(_ direction: MarketDirection) -> Color {
        direction == .buy ? CommandTheme.signalGreen : CommandTheme.signalAmber
    }

    // MARK: Actions

    private var actionsPanel: some View {
        VStack(spacing: 9) {
            NavigationLink {
                CollectIntelligenceView(state: state)
            } label: {
                Text("Collect from Screenshots")
                    .font(.commandTitle(15))
                    .foregroundStyle(CommandTheme.background)
                    .frame(maxWidth: .infinity, minHeight: CommandTheme.minimumTapTarget)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(CommandTheme.brass)
                    )
            }
            .buttonStyle(.plain)

            Button("Enter by Hand") {
                showingManualEntry = true
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
        }
    }
}

// MARK: - Manual entry

/// A form for entering the essentials when OCR has nothing to work with.
///
/// This exists because the honest alternative — refusing to advise until the
/// player has screenshots — is worse. Typing in your own situation is not
/// second-class data; it is observed, just observed by a person.
struct ManualIntelligenceSheet: View {
    @Bindable var state: CabinetState
    @Environment(\.dismiss) private var dismiss

    @State private var provinceName = ""
    @State private var morale: Double = 80
    @State private var terrain: Terrain = .plains
    @State private var isCapital = false

    @State private var armyUnit = ""
    @State private var armyLevel = 1
    @State private var armyCount = 10

    @State private var dayOfGame = 1
    @State private var victoryPoints = 0

    private var catalogue: UnitCatalogue { .shared }

    private var allUnits: [String] {
        UnitCategory.allCases.flatMap { catalogue.unitNames(in: $0) }
    }

    private var levelsForSelectedUnit: [Int] {
        guard !armyUnit.isEmpty else { return [1] }
        let levels = catalogue.describedLevels(of: armyUnit)
        return levels.isEmpty ? [1] : levels
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Panel(title: "The Round") {
                        Stepper("Day of game: \(dayOfGame)", value: $dayOfGame, in: 1...200)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.inkSecondary)
                            .tint(CommandTheme.brass)
                        Stepper("Victory points: \(victoryPoints)", value: $victoryPoints, in: 0...10_000, step: 10)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.inkSecondary)
                            .tint(CommandTheme.brass)
                        Button("Save Round") {
                            Task {
                                await state.updateNation { nation in
                                    nation.dayOfGame = dayOfGame
                                    nation.victoryPoints = victoryPoints
                                }
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
                    }

                    Panel(title: "Add a Province") {
                        TextField("Province name", text: $provinceName)
                            .font(.system(size: 14))
                            .foregroundStyle(CommandTheme.ink)
                            .padding(10)
                            .background(CommandTheme.surfaceSunken)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        HStack {
                            Text("Morale")
                                .font(.system(size: 12))
                                .foregroundStyle(CommandTheme.inkSecondary)
                            Slider(value: $morale, in: 0...100, step: 1)
                                .tint(CommandTheme.brass)
                            Text("\(Int(morale))%")
                                .font(.commandMono(12))
                                .foregroundStyle(CommandTheme.brass)
                                .frame(width: 40, alignment: .trailing)
                        }

                        Picker("Terrain", selection: $terrain) {
                            ForEach(Terrain.landTerrain) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(CommandTheme.brass)

                        Toggle("Capital province", isOn: $isCapital)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.inkSecondary)
                            .tint(CommandTheme.brass)

                        Button("Add Province") {
                            addProvince()
                        }
                        .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass))
                        .disabled(provinceName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    Panel(title: "Add an Army") {
                        Picker("Unit", selection: $armyUnit) {
                            Text("Select…").tag("")
                            ForEach(allUnits, id: \.self) { name in
                                Text(name).tag(name)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(CommandTheme.brass)

                        if !armyUnit.isEmpty {
                            Picker("Level", selection: $armyLevel) {
                                ForEach(levelsForSelectedUnit, id: \.self) { level in
                                    Text("Level \(level)").tag(level)
                                }
                            }
                            .pickerStyle(.segmented)

                            Stepper("Count: \(armyCount)", value: $armyCount, in: 1...500)
                                .font(.system(size: 12))
                                .foregroundStyle(CommandTheme.inkSecondary)
                                .tint(CommandTheme.brass)

                            Button("Add to New Army") {
                                addArmy()
                            }
                            .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass))
                        }
                    }

                    Button("Done") { dismiss() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                .padding(16)
            }
            .background(CommandTheme.background)
            .navigationTitle("Manual Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(CommandTheme.surface, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .onAppear {
            dayOfGame = state.activeCampaign?.nation.dayOfGame ?? 1
            victoryPoints = state.activeCampaign?.nation.victoryPoints ?? 0
        }
    }

    private func addProvince() {
        let name = provinceName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        var provinces = state.activeCampaign?.provinces ?? []
        // Entering the same name twice updates rather than duplicates.
        if let index = provinces.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            provinces[index].morale = morale
            provinces[index].terrain = terrain
            provinces[index].isCapital = isCapital
            provinces[index].observedAt = Date()
        } else {
            provinces.append(ProvinceRecord(
                name: name,
                isCapital: isCapital,
                isUrban: terrain == .urban,
                morale: morale,
                produces: nil,
                terrain: terrain,
                buildings: [],
                isOwned: true,
                provenance: .observed,
                observedAt: Date()
            ))
        }
        Task {
            await state.replaceProvinces(provinces)
            provinceName = ""
        }
    }

    private func addArmy() {
        guard !armyUnit.isEmpty else { return }
        guard catalogue.resolve(unit: armyUnit, level: armyLevel,
                                doctrine: state.activeCampaign?.nation.doctrine ?? .allies).record != nil else {
            return
        }
        var armies = state.activeCampaign?.armies ?? []
        let unit = ArmyUnit(unit: armyUnit, level: armyLevel, count: armyCount)

        // Append to the most recent hand-entered army, so building one formation
        // does not create one army per unit type.
        if let index = armies.lastIndex(where: {
            $0.isFriendly && $0.provenance == .observed && $0.provinceName == nil
        }) {
            armies[index].units.append(unit)
        } else {
            armies.append(ArmyRecord(
                name: "My Army",
                owner: state.activeCampaign?.nation.name ?? "My Nation",
                doctrine: state.activeCampaign?.nation.doctrine ?? .allies,
                isFriendly: true,
                units: [unit],
                terrain: .plains,
                provinceName: nil,
                destination: nil,
                arrivalAt: nil,
                provenance: .observed,
                observedAt: Date()
            ))
        }
        Task { await state.replaceArmies(armies) }
    }
}
