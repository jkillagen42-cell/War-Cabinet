import SwiftUI

/// The single source of design truth for the command centre.
///
/// The palette is deliberately narrow: a dark charcoal-green field, brass for
/// authority, and exactly three signal colours that mean the same thing
/// everywhere in the app. Signal colour is never used decoratively, because in
/// a command interface a green edge has to mean "sound" every time.
enum CommandTheme {

    // MARK: Surfaces

    static let background = Color(hex: 0x0D1310)
    static let surface = Color(hex: 0x151E19)
    static let surfaceRaised = Color(hex: 0x1C2822)
    static let surfaceSunken = Color(hex: 0x0A0F0C)
    static let hairline = Color(hex: 0x2A3A31)

    // MARK: Ink

    static let ink = Color(hex: 0xE9EFE8)
    static let inkSecondary = Color(hex: 0x9DAE9F)
    static let inkTertiary = Color(hex: 0x6B7C6E)

    // MARK: Brass

    static let brass = Color(hex: 0xC9A24C)
    static let brassDim = Color(hex: 0x8D7238)

    // MARK: Signals

    static let signalGreen = Color(hex: 0x5FBF72)
    static let signalAmber = Color(hex: 0xD9A340)
    static let signalRed = Color(hex: 0xC7503F)
    static let signalSlate = Color(hex: 0x5E7A85)

    // MARK: Metrics

    static let cardRadius: CGFloat = 14
    static let minimumTapTarget: CGFloat = 48
    static let sectionSpacing: CGFloat = 18
    static let cardPadding: CGFloat = 16
}

/// Operational readiness, used for every status indicator in the app.
enum OperationalStatus: String, Codable, CaseIterable, Identifiable {
    case sound
    case caution
    case critical
    case unknown

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .sound: return CommandTheme.signalGreen
        case .caution: return CommandTheme.signalAmber
        case .critical: return CommandTheme.signalRed
        case .unknown: return CommandTheme.signalSlate
        }
    }

    var label: String {
        switch self {
        case .sound: return "Sound"
        case .caution: return "Caution"
        case .critical: return "Critical"
        case .unknown: return "Unknown"
        }
    }

    var symbolName: String {
        switch self {
        case .sound: return "checkmark.circle.fill"
        case .caution: return "exclamationmark.triangle.fill"
        case .critical: return "exclamationmark.octagon.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

// MARK: - Typography

extension Font {
    /// Monospaced digits so figures stay aligned in columns.
    static func commandMono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func commandTitle(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold, design: .default)
    }

    /// Small all-caps institutional labels, as on a staff document.
    static var commandOverline: Font {
        .system(size: 11, weight: .bold, design: .default)
    }
}
