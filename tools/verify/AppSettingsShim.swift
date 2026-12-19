// The verification harness compiles the engine without the iOS app target.
// `AppSettings` lives in Domain/CampaignStore.swift alongside UI and SwiftUI
// parts, so the harness takes this copy of the declaration instead. It must
// stay identical to the one in the app target for the fields parity reads.
import Foundation

struct AppSettings: Codable, Hashable {
    var emergencyStopEngaged: Bool = false
    var orderExpiryMinutes: Int = 480
    var captureTimeoutSeconds: Int = 600
    var respectThermalState: Bool = true
    var simulationIterations: Int = 2000

    static let `default` = AppSettings()
}
