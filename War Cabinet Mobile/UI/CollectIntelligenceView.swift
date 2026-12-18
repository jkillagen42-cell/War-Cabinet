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
    @State private var capture: (any ScreenCapturing)?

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
        .onChange(of: session.state) {
            // The session has ended (its timeout, or the stop button); ask a
            // broadcast that is still running to end too.
            if session.state != .running, capture?.isCapturing == true {
                capture?.stop()
            }
        }
        .onAppear {
            capture?.refresh()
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
        Panel(
            title: "Live Screen Capture",
            overline: "ReplayKit",
            status: capture?.isCapturing == true ? .critical : .caution
        ) {
            if let capture, capture.isCapturing {
                HStack(spacing: 8) {
                    Circle()
                        .fill(CommandTheme.signalRed)
                        .frame(width: 8, height: 8)
                        .shadow(color: CommandTheme.signalRed.opacity(0.8), radius: 5)
                    Text("RECORDING — live screen capture")
                        .font(.commandMono(12, weight: .medium))
                        .foregroundStyle(CommandTheme.signalRed)
                }

                Text("The broadcast is running and its frames are being read. It ends by itself in \(formattedTime(capture.secondsRemaining)), and stops wherever you stop it from Control Centre.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Stop Capture") {
                    capture.stop()
                    session.stop(reason: "Stopped by the Supreme Commander")
                    finishSession()
                }
                .buttonStyle(CommandButtonStyle(tint: CommandTheme.signalRed))
            } else {
                Text("iOS does not allow an app to read another app's screen directly. The supported route is a ReplayKit broadcast: start it here or from Control Centre, then tap Start Broadcast in the sheet — iOS never starts one silently — and stop it from Control Centre when done.")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("The extension runs under a hard 50 MB memory ceiling, so it downsamples each frame, reads its text with Vision inside the extension, and hands back only small text records in the shared container.")
                    .font(.system(size: 11))
                    .foregroundStyle(CommandTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().overlay(CommandTheme.hairline)

                if capture != nil {
                    Text("Watching for a broadcast. The session ends by itself in \(formattedTime(session.secondsRemaining)).")
                        .font(.system(size: 11))
                        .foregroundStyle(CommandTheme.signalAmber)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 10) {
                        Button("Watch for a Live Broadcast") {
                            armLiveCapture()
                        }
                        .buttonStyle(CommandButtonStyle(tint: CommandTheme.brass))

                        BroadcastPickerView(
                            preferredExtension: LiveCaptureWire.extensionBundleIdentifier
                        )
                        .frame(width: 44, height: 44)
                    }
                }
            }
        }
    }

    /// Arms the live capture path: starts a bounded session and watches the
    /// shared container for the broadcast the player starts.
    private func armLiveCapture() {
        if session.state != .running {
            session = CollectionSession(timeout: TimeInterval(state.settings.captureTimeoutSeconds))
            session.start()
        }

        let live = ReplayKitCapture()
        live.onFrame = { frame in
            guard let result = session.process(recognisedText: frame.text, doctrine: doctrine) else { return }
            Task { @MainActor in
                recordsApplied += await apply(result)
            }
        }
        live.onEnded = { reason in
            Task { @MainActor in
                session.stop(reason: reason)
                if let summary = session.summary {
                    await state.recordCollection(summary)
                }
                capture = nil
            }
        }
        live.arm(timeout: session.timeout)
        capture = live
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

            ForEach([PanelKind.resourceBar, .province, .armyComposition, .armyInfo, .productionQueue, .constructionQueue, .researchTree, .diplomacy, .market, .espionageReport], id: \.self) { panel in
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

    /// Merges an extraction into the campaign through the state's one path —
    /// the same one a shared screenshot applies through.
    private func apply(_ result: ExtractionResult) async -> Int {
        let applied = await state.applyExtraction(result)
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
