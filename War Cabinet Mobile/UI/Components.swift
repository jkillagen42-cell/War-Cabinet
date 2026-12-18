import SwiftUI

// MARK: - Panel

/// A command-centre panel: a raised surface with an optional header.
struct Panel<Content: View>: View {
    var title: String?
    var overline: String?
    var status: OperationalStatus?
    var accent: Color = CommandTheme.hairline
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || overline != nil || status != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let overline {
                            Text(overline.uppercased())
                                .font(.commandOverline)
                                .kerning(1.2)
                                .foregroundStyle(CommandTheme.brassDim)
                        }
                        if let title {
                            Text(title)
                                .font(.commandTitle(16))
                                .foregroundStyle(CommandTheme.ink)
                        }
                    }
                    Spacer(minLength: 8)
                    if let status {
                        StatusDot(status: status)
                    }
                }
            }
            content
        }
        .padding(CommandTheme.cardPadding)
        .background(CommandTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CommandTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CommandTheme.cardRadius, style: .continuous)
                .strokeBorder(accent.opacity(0.4), lineWidth: 1)
        )
    }
}

// MARK: - Status

/// The one place a signal colour is shown as a dot, so it reads identically
/// everywhere in the app.
struct StatusDot: View {
    var status: OperationalStatus
    var glow: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(status.color)
                .frame(width: 8, height: 8)
                .shadow(color: glow ? status.color.opacity(0.7) : .clear, radius: glow ? 5 : 0)
            Text(status.label.uppercased())
                .font(.commandMono(10, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(status.color)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(status.label) status")
    }
}

/// A horizontal readiness bar for one department.
struct ReadinessBar: View {
    var status: OperationalStatus
    var value: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(CommandTheme.surfaceSunken)
                Capsule()
                    .fill(status.color)
                    .frame(width: max(4, geometry.size.width * max(0, min(1, value))))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

// MARK: - Figures

/// A labelled figure, as on a staff return.
struct StatBlock: View {
    var label: String
    var value: String
    var detail: String?
    var status: OperationalStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.commandOverline)
                .kerning(0.8)
                .foregroundStyle(CommandTheme.inkTertiary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.commandMono(20, weight: .medium))
                    .foregroundStyle(status?.color ?? CommandTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let detail {
                    Text(detail)
                        .font(.commandMono(11))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Actions

/// The primary action in a view: full width, unmistakable, 48pt tall.
struct CommandButtonStyle: ButtonStyle {
    var tint: Color = CommandTheme.brass
    var filled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.commandTitle(15))
            .foregroundStyle(filled ? CommandTheme.background : tint)
            .frame(maxWidth: .infinity, minHeight: CommandTheme.minimumTapTarget)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(filled ? tint : CommandTheme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(tint.opacity(filled ? 0 : 0.6), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A destructive or negative action, quieter than the primary.
struct SecondaryButtonStyle: ButtonStyle {
    var tint: Color = CommandTheme.inkSecondary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.commandTitle(14))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: CommandTheme.minimumTapTarget)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(CommandTheme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(CommandTheme.hairline, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Empty state

/// Shown where there is nothing yet, with a line about why that is honest.
struct EmptyState: View {
    var symbol: String
    var title: String
    var detail: String
    var action: (title: String, perform: () -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(CommandTheme.inkTertiary)
            Text(title)
                .font(.commandTitle(15))
                .foregroundStyle(CommandTheme.ink)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(CommandTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(action.title, action: action.perform)
                    .buttonStyle(SecondaryButtonStyle(tint: CommandTheme.brass))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 20)
    }
}

// MARK: - Provenance badge

/// Shows where a figure came from. Never decorative: it appears exactly where a
/// number could otherwise be mistaken for a certainty.
struct ProvenanceBadge: View {
    var provenance: Provenance

    private var tint: Color {
        switch provenance {
        case .observed: return CommandTheme.signalGreen
        case .derived: return CommandTheme.brass
        case .estimated: return CommandTheme.signalAmber
        case .unreadable: return CommandTheme.signalRed
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: provenance.symbolName)
                .font(.system(size: 8, weight: .bold))
            Text(provenance.label.uppercased())
                .font(.commandMono(9, weight: .semibold))
                .kerning(0.4)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(tint.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

// MARK: - Section heading

struct SectionHeading: View {
    var text: String

    var body: some View {
        Text(text.uppercased())
            .font(.commandOverline)
            .kerning(1.4)
            .foregroundStyle(CommandTheme.brassDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
    }
}

// MARK: - Screen scaffold

/// Every screen sits on the same field, with the same title treatment.
struct CommandScreen<Content: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CommandTheme.sectionSpacing) {
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkTertiary)
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(CommandTheme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CommandTheme.surface, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}
