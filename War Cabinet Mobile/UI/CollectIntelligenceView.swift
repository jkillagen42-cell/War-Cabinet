import SwiftUI
import PhotosUI

/// The collection screen: pick screenshots, or run a live capture session, and
/// watch what the app reads out of them.
struct CollectIntelligenceView: View {
    @Bindable var state: CabinetState

    @State private var session = CollectionSession()
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isProcessing = false
    @State private var guidance: [PanelKind] = []

    private var doctrine: Doctrine {
        state.activeCampaign?.nation.doctrine ?? .allies
    }

    var body: some View {
        CommandScreen(title: "Collect Intelligence") {
            sessionHeader
            if session.state == .running || session.state == .stopped || session.state == .finished {
                progressPanel
            }
            if session.state == .idle {
                startPanel
            } else {
                pickerPanel
            }
            liveCapturePanel
            if !session.log.isEmpty {
                logPanel
            }
            guidancePanel
        }
        .onChange(of: pickerItems) {
            guard !pickerItems.isEmpty else { return }
            Task { await importSelected() }
        }
    }

    // MARK: Header

    private var sessionHeader: some View {
        Panel(
            title: "Collection",
            overline: session.state == .running ? "Session active" : "Read-only",
            status: session.state == .running ? .sound : .unknown
        ) {
            if session.state == .running {
                HStack(spacing: 8) {
                    Circle()
                        .fill(CommandTheme.signalRed)
                        .frame(width: 8, height: 8)
                        .shadow(color: CommandTheme.signalRed.opacity(0.8), radius: 5)
                    Text("Collecting · \(formattedTime(session.secondsRemaining)) remaining")
                        .font(.commandMono(12, weight: .medium))
                        .foregroundStyle(CommandTheme.signalRed)
                }
            } else {
                Text("Importing a screenshot only reads text already on your screen. Nothing is sent anywhere, and nothing in the game changes.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var startPanel: some View {
        Button("Start Collection Session") {
            session = CollectionSession(
                timeout: TimeInterval(state.settings.captureTimeoutSeconds)
            )
            session.start()
        }
        .buttonStyle(CommandButtonStyle())
    }

    // MARK: Progress

    private var progressPanel: some View {
        Panel(title: "Session", overline: session.state == .running ? "In progress" : "Ended") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                StatBlock(label: "Read", value: "\(session.framesRead)")
                StatBlock(label: "Skipped", value: "\(session.framesSkipped)")
                StatBlock(
                    label: "Unreadable",
                    value: "\(session.framesUnreadable)",
                    status: session.framesUnreadable > 0 ? .caution : nil
                )
                StatBlock(label: "Records", value: "\(session.recordsCreated)")
            }

            if session.state == .running {
                Button("Stop Collection") {
                    session.stop()
                    finishSession()
                }
                .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalRed))
            } else {
                Button("Start a New Session") {
                    session = CollectionSession(timeout: TimeInterval(state.settings.captureTimeoutSeconds))
                    session.start()
                }
                .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
            }
        }
    }

    // MARK: Picker

    private var pickerPanel: some View {
        VStack(spacing: 10) {
            if isProcessing {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8).tint(CommandTheme.brass)
                    Text("Reading screenshots…")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: 30,
                    matching: .screenshots
                ) {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.stack.fill")
                            .font(.system(size: 14))
                        Text("Import Screenshots")
                            .font(.commandTitle(15))
                    }
                    .foregroundStyle(CommandTheme.background)
                    .frame(maxWidth: .infinity, minHeight: CommandTheme.minimumTapTarget)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(CommandTheme.brass)
                    )
                }
                .disabled(session.state != .running)

                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: 30,
                    matching: .images
                ) {
                    Text("Import Any Image")
                        .font(.system(size: 12))
                }
                .disabled(session.state != .running)
            }
        }
    }

    // MARK: Live capture

    private var liveCapturePanel: some View {
        Panel(title: "Live Screen Capture", overline: "ReplayKit", status: .caution) {
            Text("iOS does not allow an app to read another app's screen directly. The supported route is a ReplayKit broadcast: you start it from Control Centre, play the game, and stop it when done.")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("A broadcast extension runs under a hard 50 MB memory ceiling, so it downsamples frames and recognises text inside the extension, handing back only small structured records. Screenshots remain the more reliable route and are recommended.")
                .font(.system(size: 11))
                .foregroundStyle(CommandTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)

            Divider().overlay(CommandTheme.hairline)

            HStack(spacing: 7) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(CommandTheme.signalAmber)
                Text("Live capture is not active in this build. Use screenshot import.")
                    .font(.system(size: 11))
                    .foregroundStyle(CommandTheme.signalAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Log

    private var logPanel: some View {
        Panel(title: "Session Log", overline: "\(session.log.count) entries") {
            ForEach(session.log.suffix(30).reversed()) { entry in
                HStack(alignment: .top, spacing: 7) {
                    Circle()
                        .fill(entry.status.color)
                        .frame(width: 5, height: 5)
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.message)
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(entry.at.formatted(date: .omitted, time: .standard))
                            .font(.commandMono(9))
                            .foregroundStyle(CommandTheme.inkTertiary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: Guidance

    private var guidancePanel: some View {
        Panel(title: "What to Capture", overline: "Panel by panel") {
            Text("Each screen has its own extractor. Capture these to give the cabinet a complete picture:")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach([PanelKind.resourceBar, .province, .armyComposition, .armyInfo, .productionQueue, .constructionQueue, .researchTree, .diplomacy, .espionageReport], id: \.self) { panel in
                HStack(alignment: .top, spacing: 8) {
                    Text(panel.rawValue)
                        .font(.commandMono(10, weight: .semibold))
                        .foregroundStyle(CommandTheme.brass)
                        .frame(width: 116, alignment: .leading)
                    Text(panel.captureHint)
                        .font(.system(size: 11))
                        .foregroundStyle(CommandTheme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Actions

    private func importSelected() async {
        guard session.state == .running else {
            pickerItems = []
            return
        }
        isProcessing = true
        var created = 0

        for item in pickerItems {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            guard let result = await session.process(imageData: data, doctrine: doctrine) else { continue }
            created += await apply(result)
        }

        recordsApplied += created
        pickerItems = []
        isProcessing = false

        if let summary = session.summary {
            await state.recordCollection(summary)
        }
    }

    @State private var recordsApplied = 0

    /// Merges an extraction into the campaign, replacing records that describe
    /// the same thing and adding the rest.
    private func apply(_ result: ExtractionResult) async -> Int {
        guard let campaign = state.activeCampaign else { return 0 }
        var applied = 0

        if let economy = result.economy {
            await state.setEconomy(economy)
            applied += 1
        }

        if !result.provinces.isEmpty {
            var provinces = campaign.provinces
            for incoming in result.provinces {
                if let index = provinces.firstIndex(where: {
                    $0.name.lowercased() == incoming.name.lowercased()
                }) {
                    var merged = incoming
                    merged.id = provinces[index].id
                    provinces[index] = merged
                } else {
                    provinces.append(incoming)
                }
            }
            await state.replaceProvinces(provinces)
            applied += result.provinces.count
        }

        if !result.armies.isEmpty {
            var armies = campaign.armies
            armies.append(contentsOf: result.armies)
            await state.replaceArmies(armies)
            applied += result.armies.count
        }

        if !result.production.isEmpty {
            var production = campaign.production
            production.append(contentsOf: result.production)
            await state.setProduction(production)
            applied += result.production.count
        }

        if !result.intel.isEmpty {
            for report in result.intel {
                await state.addIntel(report)
            }
            applied += result.intel.count
        }

        session.finish()
        return applied
    }

    private func finishSession() {
        Task {
            if let summary = session.summary {
                await state.recordCollection(summary)
            }
        }
    }

    private func formattedTime(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
