import SwiftUI

/// The app's root: either the first-launch onboarding or the command shell.
struct RootView: View {
    @State private var state = CabinetState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !state.isLoaded {
                LaunchView()
            } else if state.campaigns.isEmpty {
                OnboardingView(state: state)
            } else {
                CommandShell(state: state)
            }
        }
        .preferredColorScheme(.dark)
        .tint(CommandTheme.brass)
        .task {
            if !state.isLoaded {
                await state.load()
            }
            // A screenshot shared while the app was closed is imported as
            // soon as the app opens.
            await state.importPendingShares()
        }
        .onChange(of: scenePhase) {
            // A screenshot shared while the app was in the background is
            // imported when the app comes back to the front.
            if scenePhase == .active {
                Task { await state.importPendingShares() }
            }
        }
    }
}

/// Shown while the campaign store is opening.
private struct LaunchView: View {
    var body: some View {
        ZStack {
            CommandTheme.background.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "star.circle")
                    .font(.system(size: 44, weight: .ultraLight))
                    .foregroundStyle(CommandTheme.brass)
                Text("WAR CABINET")
                    .font(.commandOverline)
                    .kerning(3)
                    .foregroundStyle(CommandTheme.inkSecondary)
                ProgressView()
                    .tint(CommandTheme.brass)
                    .padding(.top, 8)
            }
        }
    }
}

/// The five-tab command shell.
struct CommandShell: View {
    @Bindable var state: CabinetState
    @State private var selection: Tab = .supremeCommand

    enum Tab: Hashable {
        case supremeCommand, cabinet, orders, intelligence, calculator
    }

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack {
                SupremeCommandView(state: state)
            }
            .tabItem { Label("Command", systemImage: "star.circle.fill") }
            .tag(Tab.supremeCommand)

            NavigationStack {
                CabinetView(state: state)
            }
            .tabItem { Label("Cabinet", systemImage: "person.3.fill") }
            .tag(Tab.cabinet)

            NavigationStack {
                OrderCentreView(state: state)
            }
            .tabItem { Label("Orders", systemImage: "tray.full.fill") }
            .badge(pendingBadge)
            .tag(Tab.orders)

            NavigationStack {
                IntelligenceView(state: state)
            }
            .tabItem { Label("Intel", systemImage: "eye.fill") }
            .tag(Tab.intelligence)

            NavigationStack {
                CombatCalculatorView(state: state)
            }
            .tabItem { Label("Combat", systemImage: "scope") }
            .tag(Tab.calculator)
        }
        .tint(CommandTheme.brass)
    }

    /// Pending orders, shown on the Orders tab so the inbox's contents are
    /// visible without opening it. Zero hides the badge entirely.
    private var pendingBadge: Int {
        state.activeOrders.filter { $0.status == .pending }.count
    }
}
