import SwiftUI

/// First launch: name the round and pick the doctrine.
///
/// Nothing else is asked for. No account, no login, no game credentials — the
/// app never needs to know who you are in the game, only what round you are
/// fighting.
struct OnboardingView: View {
    @Bindable var state: CabinetState

    @State private var roundName = ""
    @State private var doctrine: Doctrine = .allies

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeading(text: "The round")
                        TextField("e.g. Europe 22, round 3", text: $roundName)
                            .font(.commandMono(16))
                            .foregroundStyle(CommandTheme.ink)
                            .padding(14)
                            .background(CommandTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(CommandTheme.hairline, lineWidth: 1)
                            )
                            .autocorrectionDisabled()
                        Text("Campaigns are kept apart. Each round gets its own intelligence, orders and history.")
                            .font(.system(size: 12))
                            .foregroundStyle(CommandTheme.inkTertiary)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeading(text: "Your doctrine")
                        ForEach(Doctrine.allCases) { option in
                            DoctrineRow(doctrine: option, isSelected: doctrine == option) {
                                doctrine = option
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeading(text: "What this app does")
                        BulletLine("Advises. Eleven departments read your campaign and submit orders for your approval.")
                        BulletLine("Never acts. Nothing here can move a unit or spend a resource. You carry out every order yourself.")
                        BulletLine("Stays on the phone. No account, no server, no game password.")
                    }

                    Button("Assume Command") {
                        Task {
                            await state.createCampaign(name: roundName, doctrine: doctrine)
                        }
                    }
                    .buttonStyle(CommandButtonStyle())
                    .padding(.top, 6)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
            .background(CommandTheme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(CommandTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("WAR CABINET")
                .font(.commandOverline)
                .kerning(3.5)
                .foregroundStyle(CommandTheme.brass)
            Text("Mobile Strategic Command")
                .font(.commandTitle(24))
                .foregroundStyle(CommandTheme.ink)
            Text("Your cabinet of generals for Call of War. They advise; you decide.")
                .font(.system(size: 13))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(.top, 8)
    }
}

private struct DoctrineRow: View {
    var doctrine: Doctrine
    var isSelected: Bool
    var onTap: () -> Void

    private var blurb: String {
        switch doctrine {
        case .allies: return "Cheaper, faster production. Balanced units, no dramatic strengths."
        case .axis: return "More damage and hitpoints at higher cost. Built to trade blows."
        case .comintern: return "Cheapest units, weaker individually. Wins by mass and terrain."
        case .panAsian: return "Terrain specialists with fewer hitpoints. Fights best in cover."
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? CommandTheme.brass : CommandTheme.inkTertiary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(doctrine.rawValue)
                        .font(.commandTitle(15))
                        .foregroundStyle(CommandTheme.ink)
                    Text(blurb)
                        .font(.system(size: 12))
                        .foregroundStyle(CommandTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(CommandTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isSelected ? CommandTheme.brass.opacity(0.7) : CommandTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct BulletLine: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(CommandTheme.brassDim)
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(CommandTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
