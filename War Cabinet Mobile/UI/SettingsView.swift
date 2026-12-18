import SwiftUI
import UIKit

/// Settings and diagnostics: the emergency stop, simulation limits, data export,
/// and an honest read on what this build can and cannot do.
struct SettingsView: View {
    @Bindable var state: CabinetState
    @Environment(\.dismiss) private var dismiss

    @State private var showingExport = false
    @State private var exportData: Data?
    @State private var showingImport = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CommandTheme.sectionSpacing) {
                    emergencyStopPanel
                    processingPanel
                    dataPanel
                    diagnosticsPanel
                    limitationsPanel
                    aboutPanel
                }
                .padding(16)
            }
            .background(CommandTheme.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(CommandTheme.surface, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .sheet(isPresented: $showingExport) {
                if let exportData {
                    ShareSheet(items: [exportData])
                }
            }
            .fileImporter(
                isPresented: $showingImport,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .alert("War Cabinet", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("OK") { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }

    // MARK: Emergency stop

    private var emergencyStopPanel: some View {
        Panel(
            title: "Emergency Stop",
            overline: "Safety",
            status: state.settings.emergencyStopEngaged ? .critical : .sound
        ) {
            Text("While engaged, the cabinet may advise but cannot propose orders, and no order can be approved. Use it when you want the picture without the pressure to act.")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(state.settings.emergencyStopEngaged ? "Release Emergency Stop" : "Engage Emergency Stop") {
                Task {
                    await state.engageEmergencyStop(!state.settings.emergencyStopEngaged)
                }
            }
            .buttonStyle(CommandButtonStyle(
                tint: state.settings.emergencyStopEngaged ? CommandTheme.signalGreen : CommandTheme.signalRed
            ))
        }
    }

    // MARK: Processing

    private var processingPanel: some View {
        Panel(title: "Simulation", overline: "Performance") {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Monte Carlo runs")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkSecondary)
                    Spacer()
                    Text("\(state.settings.simulationIterations)")
                        .font(.commandMono(12))
                        .foregroundStyle(CommandTheme.brass)
                }
                Slider(
                    value: Binding(
                        get: { Double(state.settings.simulationIterations) },
                        set: { newValue in
                            Task { await state.updateSettings { $0.simulationIterations = Int(newValue) } }
                        }
                    ),
                    in: 200...10_000,
                    step: 100
                )
                .tint(CommandTheme.brass)
            }

            Toggle("Reduce work when the phone is warm", isOn: Binding(
                get: { state.settings.respectThermalState },
                set: { newValue in
                    Task { await state.updateSettings { $0.respectThermalState = newValue } }
                }
            ))
            .font(.system(size: 12))
            .foregroundStyle(CommandTheme.inkSecondary)
            .tint(CommandTheme.brass)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Collection timeout")
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkSecondary)
                    Spacer()
                    Text("\(state.settings.captureTimeoutSeconds / 60) min")
                        .font(.commandMono(12))
                        .foregroundStyle(CommandTheme.brass)
                }
                Slider(
                    value: Binding(
                        get: { Double(state.settings.captureTimeoutSeconds) },
                        set: { newValue in
                            Task { await state.updateSettings { $0.captureTimeoutSeconds = Int(newValue) } }
                        }
                    ),
                    in: 60...1800,
                    step: 60
                )
                .tint(CommandTheme.brass)
            }

            HStack {
                Text("Order lifetime")
                    .font(.system(size: 12))
                    .foregroundStyle(CommandTheme.inkSecondary)
                Spacer()
                Text("\(state.settings.orderExpiryMinutes / 60) h")
                    .font(.commandMono(12))
                    .foregroundStyle(CommandTheme.brass)
            }
        }
    }

    // MARK: Data

    private var dataPanel: some View {
        Panel(title: "Campaign Data", overline: "Stays on this phone") {
            Text("Everything lives in this app's storage. Nothing is uploaded. Export gives you a versioned JSON file for your own records or to move into the desktop War Cabinet.")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Export Campaign") {
                Task {
                    do {
                        exportData = try await state.exportActiveCampaign()
                        showingExport = exportData != nil
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
            .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
            .disabled(state.activeCampaign == nil)

            Button("Import Campaign") {
                showingImport = true
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        Task {
            do {
                guard let url = try result.get().first else { return }
                // Files chosen from outside the sandbox need explicit access.
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                try await state.importCampaign(from: data)
                message = "Campaign imported."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    // MARK: Diagnostics

    private var diagnosticsPanel: some View {
        Panel(
            title: "Diagnostics",
            overline: "This device",
            status: state.catalogueError == nil ? .sound : .critical
        ) {
            DiagnosticsRow(label: "Rules version", value: CombatEngine.rulesVersion)
            DiagnosticsRow(
                label: "Unit records",
                value: "\(UnitCatalogue.shared.records.count)"
            )
            DiagnosticsRow(
                label: "Unit types",
                value: "\(UnitCatalogue.shared.unitNames.count)"
            )
            DiagnosticsRow(label: "Thermal state", value: thermalDescription)
            DiagnosticsRow(label: "Schema", value: "\(InterchangeDocument.currentSchemaVersion)")

            if let error = state.catalogueError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(CommandTheme.signalRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var thermalDescription: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    // MARK: Limitations

    private var limitationsPanel: some View {
        Panel(title: "What This Build Does Not Do", overline: "Honest limits", status: .caution) {
            LimitationLine("It cannot act in the game. Bytro's terms forbid automated access, and iOS does not let one app drive another.")
            LimitationLine("It has no official integration, because Call of War has no public API. Orders are carried out by you.")
            LimitationLine("Live screen capture is a ReplayKit broadcast: you start it from Control Centre (or the picker in Collection) and stop it from there or with the stop button. It ends itself at its timeout.")
            LimitationLine("Panels it has not been taught to read — the market, for one — are recognised but not extracted.")
            LimitationLine("Non-Allies unit statistics are estimated from the published doctrine percentages, and marked as estimates everywhere they appear.")
        }
    }

    private var aboutPanel: some View {
        Panel(title: "War Cabinet Mobile", overline: "About") {
            Text("A companion for Call of War. It reads your screens, reasons about your campaign, and brings you the cabinet's advice. The decision, and the doing, stay yours.")
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Not affiliated with Stillfront Supremacy GmbH, Bytro, or the Call of War team.")
                .font(.system(size: 11))
                .foregroundStyle(CommandTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DiagnosticsRow: View {
    var label: String
    var value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
            Spacer()
            Text(value)
                .font(.commandMono(11))
                .foregroundStyle(CommandTheme.ink)
        }
    }
}

private struct LimitationLine: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "minus")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(CommandTheme.inkTertiary)
                .padding(.top, 4)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(CommandTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Share sheet

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
