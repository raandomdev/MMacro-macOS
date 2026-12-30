import Combine
import SwiftUI

/// The sidebar's sections (the 1.6 window's pages; Accounts and its Background session are Windows-only).
enum Tab: String, CaseIterable, Identifiable {
    case dashboard, macro, fishing, items, merchant, stats, discord, report, credits
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .macro: "General"
        case .fishing: "Auto Fishing"
        case .items: "Items and Potions"
        case .merchant: "Merchants and Eden"
        case .stats: "Stats"
        case .credits: "Credits"
        case .report: "Report a Bug"
        case .discord: "Discord and Server"
        }
    }

    var sub: String {
        switch self {
        case .dashboard: "What MMacro is doing now"
        case .macro: "Keeps MMacro running for hours"
        case .fishing: "Walks to the ocean, catches fish, sells at Captain Flarg's shop"
        case .items: "Biome items, potions, crafting and quests"
        case .merchant: "Auto Fishing and Eden Detector can't run together"
        case .stats: "What MMacro did, and every biome seen"
        case .credits: "Who made MMacro"
        case .report: "Saves a file you can post, with logs"
        case .discord: "Webhook, private server link, pings and Discord bot"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .macro: "gearshape"
        case .fishing: "fish"
        case .items: "flask"
        case .merchant: "bag"
        case .stats: "chart.bar"
        case .credits: "heart"
        case .report: "ladybug"
        case .discord: "bubble.left.and.bubble.right"
        }
    }
}

/// Which buttons the Calibrator shows: all of them, or just some (Play, Contract).
struct CalRequest: Identifiable {
    let id = UUID()
    let points: [(String, String)]?
}

/// UI-only state.
final class UIState: ObservableObject {
    @Published var cal: CalRequest?
}

/// The sidebar: brand, the sections with a sliding glass pill, Start / Stop at the foot.
struct Sidebar: View {
    @EnvironmentObject var macro: Macro
    @Binding var tab: Tab
    @Namespace private var ns

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image("axolotl").resizable().interpolation(.high).frame(width: 22, height: 22).clipShape(Circle())
                Text(Macro.TITLE).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.Text)
                Spacer()
                Text(Macro.VERSION).font(.system(size: 11)).foregroundStyle(Theme.Dim)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            GlassGroup(spacing: 2) {
                VStack(spacing: 2) {
                    ForEach(Tab.allCases) { t in item(t) }
                }
            }
            .padding(.top, 20)
            Spacer(minLength: 12)
            VStack(spacing: 10) {
                StatusPill(text: macro.phase, colour: Color(nsColor: macro.phaseColour), running: macro.running)
                if macro.running {
                    Button {
                        macro.stop()
                    } label: {
                        Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity).padding(.vertical, 3)
                    }
                    .glassButton()
                    .disabled(macro.stopping)
                    .keyboardShortcut(".", modifiers: [.command])
                } else {
                    Button {
                        macro.setPhase("starting", Theme.good)
                        macro.start()
                    } label: {
                        Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 3)
                    }
                    .glassButton(prominent: true)
                    .tint(Theme.Accent)
                    .keyboardShortcut(.return, modifiers: [.command])
                }
                HStack(spacing: 6) {
                    key("F1"); Text("start")
                    key("F2"); Text("stop")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.Dim)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(width: 210)
        .frame(maxHeight: .infinity)
    }

    private func item(_ t: Tab) -> some View {
        let on = tab == t
        return Button {
            withAnimation(.smooth(duration: 0.25)) { tab = t }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: t.icon).frame(width: 16).foregroundStyle(on ? Theme.Accent : Theme.Dim)
                Text(t.title).foregroundStyle(on ? Theme.Text : Theme.Dim)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: on ? .semibold : .regular))
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
            .background { if on { pill } }
        }
        .buttonStyle(.plain)
    }

    /// The selected section's pill: one glass shape that slides between rows.
    @ViewBuilder private var pill: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        if #available(macOS 26.0, *) {
            shape.fill(.clear).glassEffect(.regular.tint(Theme.Accent.opacity(0.18)), in: shape)
                .matchedGeometryEffect(id: "pill", in: ns)
        } else {
            shape.fill(Theme.Accent.opacity(0.14)).matchedGeometryEffect(id: "pill", in: ns)
        }
    }

    private func key(_ k: String) -> some View {
        Text(k).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(Theme.Text)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.Edge, lineWidth: 1))
    }
}

struct ContentView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject var macro: Macro
    @EnvironmentObject var prefs: Prefs
    @StateObject private var uiState = UIState()
    @State private var tab: Tab = .dashboard

    private let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            WindowBackdrop().ignoresSafeArea()
            LinearGradient(colors: [Theme.Bg.opacity(0.92), Theme.Accent.opacity(0.10), Theme.Bg.opacity(0.95)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            HStack(spacing: 0) {
                Sidebar(tab: $tab)
                    .background(Theme.Sunk.opacity(0.35))
                Divider().overlay(Theme.Edge)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        if !macro.permissionsOK { PermissionsCard() }
                        page
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .id(tab)                                     // each section opens at its top
            }
        }
        .navigationTitle(macro.windowTitle)
        .preferredColorScheme(.dark)
        .environmentObject(uiState)
        .sheet(item: $uiState.cal) { req in
            CalibratorView(only: req.points).environmentObject(macro)
        }
        .onReceive(timer) { _ in macro.refreshPermissions() }
        .onChange(of: prefs.edenOn) { _, on in
            if on && prefs.fishOn {
                prefs.edenOn = false
                Alerts.warn(Macro.TITLE, "Auto Fishing and Eden Detector can't run together. Turn off Auto Fishing first.")
            }
        }
        .onChange(of: prefs.craftHp) { _, on in
            if on && prefs.craftOn {
                prefs.craftHp = false
                Alerts.warn(Macro.TITLE, "Auto Heavenly Potion and Auto Craft can't run together. Turn off Auto Craft first.")
            }
        }
        .onChange(of: prefs.craftOn) { _, on in
            if on && prefs.craftHp {
                prefs.craftOn = false
                Alerts.warn(Macro.TITLE, "Auto Heavenly Potion and Auto Craft can't run together. "
                            + "Turn off Auto Heavenly Potion first.")
            }
        }
        .onChange(of: prefs.fishOn) { _, on in
            if on && prefs.edenOn {
                prefs.fishOn = false
                Alerts.warn(Macro.TITLE, "Auto Fishing and Eden Detector can't run together. Turn off Eden Detector first.")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tab.title).font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.Text)
                Text(tab.sub).font(.system(size: 13)).foregroundStyle(Theme.Dim)
            }
            Spacer()
            headExtra
        }
    }

    /// The main switch of a section, next to its title.
    @ViewBuilder private var headExtra: some View {
        switch tab {
        case .fishing:
            Toggle("Auto Fishing", isOn: $prefs.fishOn).toggleStyle(.switch).tint(Theme.Accent)
                .font(.system(size: 13)).foregroundStyle(Theme.Dim)
        case .stats:
            Button("Open in a window") { openWindow(id: "stats") }.glassButton().controlSize(.small)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .dashboard: DashboardPage()
        case .macro: MacroPage()
        case .fishing: FishingPage()
        case .items: ItemsPage()
        case .merchant: MerchantPage()
        case .stats: StatsView(embedded: true)
        case .credits: CreditsPage()
        case .report: ReportPage()
        case .discord: DiscordPage()
        }
    }
}

struct StatusPill: View {
    let text: String
    let colour: Color
    let running: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(running ? Theme.Good : Theme.Dim).frame(width: 7, height: 7)
            Text(text).lineLimit(1).truncationMode(.tail)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(colour)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .glassCapsule(tint: running ? Theme.Good : nil)
    }
}

/// Shown until Accessibility and Screen Recording are both on.
struct PermissionsCard: View {
    @EnvironmentObject var macro: Macro

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("MMacro needs two permissions", systemImage: "lock.shield")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
                Text("Accessibility lets it press keys and click in Roblox. Screen Recording lets it see the game. "
                     + "Turn both on for MMacro, then come back here.")
                    .font(.system(size: 11)).foregroundStyle(Theme.Dim).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Accessibility") {
                        Input.askTrust()
                        openSettings("Privacy_Accessibility")
                    }
                    .glassButton()
                    .overlay(alignment: .topTrailing) { tick(Input.trusted) }
                    Button("Screen Recording") {
                        ScreenCapture.ask()
                        openSettings("Privacy_ScreenCapture")
                    }
                    .glassButton()
                    .overlay(alignment: .topTrailing) { tick(ScreenCapture.allowed) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    private func tick(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(on ? Theme.Good : Theme.Dim)
            .font(.system(size: 10))
            .offset(x: 4, y: -4)
    }

    private func openSettings(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(u)
        }
    }
}
