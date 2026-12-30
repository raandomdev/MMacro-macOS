import SwiftUI

/// Biome now, what the macro is doing, recent biomes, Discord and the automation switches in one place.
struct DashboardPage: View {
    @EnvironmentObject var macro: Macro
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        // one slow tick for the clocks: nothing here needs to redraw faster
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            VStack(spacing: 12) {
                Card {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Biome now").font(.system(size: 11)).foregroundStyle(Theme.Dim)
                        Text(macro.biomeText.isEmpty ? "Not read yet" : macro.biomeText)
                            .font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.Text)
                        if macro.running && macro.biomeAt > 0 {
                            Text("for \(Dashboard.span(wall() - macro.biomeAt))").font(.system(size: 11)).foregroundStyle(Theme.Dim)
                        }
                        Text(macro.phase).font(.system(size: 12)).foregroundStyle(Color(nsColor: macro.phaseColour))
                        if macro.chalice.left() > 0 {
                            Text("Chalice: +\(Chalice.pct(macro.chalice.luck())) luck, +\(Chalice.pct(macro.chalice.speed())) roll "
                                 + "speed, \(macro.chalice.left() / 60) min left")
                                .font(.system(size: 11)).foregroundStyle(Theme.Accent)
                        }
                        if macro.running && macro.runWall > 0 {
                            Text("Running \(Dashboard.span(wall() - macro.runWall))").font(.system(size: 11)).foregroundStyle(Theme.Dim)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                }
                Card {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Recent Biomes").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Dim)
                        let recent = Stats.history().suffix(8).reversed()
                        if recent.isEmpty {
                            Text("None yet").font(.system(size: 12)).foregroundStyle(Theme.Dim)
                        }
                        ForEach(Array(recent.enumerated()), id: \.offset) { _, s in
                            HStack {
                                Text(s.biome.pretty).font(.system(size: 12)).foregroundStyle(Theme.Text)
                                Spacer()
                                Text(Dashboard.ago(wall() - s.at)).font(.system(size: 11)).foregroundStyle(Theme.Dim)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                }
                Card {
                    SettingRow(title: "Discord", hint: prefs.webhook.trimmed.isEmpty ? "No webhook set" : "Webhook set") {
                        Button("Send a test") { macro.sendTest() }.glassButton().controlSize(.small)
                    }
                }
                Card {
                    Text("Quick Switches").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Dim)
                        .padding(.horizontal, 18).padding(.top, 8)
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                              spacing: 6) {
                        CheckChip(title: "Background mode", isOn: $prefs.bgOn)
                        CheckChip(title: "Anti-AFK", isOn: $prefs.antiAfk)
                        CheckChip(title: "Clip Rare Auras", isOn: $prefs.clipOn)
                        CheckChip(title: "Auto Equip Aura", isOn: $prefs.equipOn)
                        CheckChip(title: "Auto Reconnect", isOn: $prefs.autoReconnect)
                        CheckChip(title: "Auto SC + BR", isOn: $prefs.autoItems)
                        CheckChip(title: "Auto Potions", isOn: $prefs.popOn)
                        CheckChip(title: "Auto Fishing", isOn: $prefs.fishOn)
                        CheckChip(title: "Auto Merchant Buying", isOn: $prefs.collectOn)
                        CheckChip(title: "Eden Detector", isOn: $prefs.edenOn)
                        CheckChip(title: "Auto Quest Board", isOn: $prefs.questOn)
                        CheckChip(title: "Auto Daily Quests", isOn: $prefs.dailyqOn)
                        CheckChip(title: "Auto Obby Blessing", isOn: $prefs.blessOn)
                        CheckChip(title: "Auto Fischl Shop", isOn: $prefs.fischlOn)
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 10)
                }
            }
        }
    }
}

enum Dashboard {
    static func span(_ s: Double) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? "\(t / 3600)h \(String(format: "%02d", t % 3600 / 60))m" : "\(t / 60)m \(String(format: "%02d", t % 60))s"
    }

    static func ago(_ s: Double) -> String {
        let t = Int(max(0, s))
        if t < 60 { return "just now" }
        if t < 3600 { return "\(t / 60) min ago" }
        if t < 86400 { return "\(t / 3600) h ago" }
        return "\(t / 86400) d ago"
    }
}
