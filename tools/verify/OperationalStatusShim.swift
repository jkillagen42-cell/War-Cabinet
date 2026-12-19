// The verification harness compiles the engine for macOS, where the SwiftUI
// app target is not available. `OperationalStatus` lives in
// Theme/CommandTheme.swift alongside SwiftUI colours, so the harness takes this
// copy of the declaration's enum cases instead. It must stay identical to the
// one in the app target.
enum OperationalStatus: String, Codable, CaseIterable, Identifiable {
    case sound
    case caution
    case critical
    case unknown

    var id: String { rawValue }
}
