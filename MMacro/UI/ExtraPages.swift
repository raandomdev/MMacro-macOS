import SwiftUI

// MARK: - Fischl's shop, Daily Quests and the obby

struct DailyCard: View {
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        Card(title: "Every day") {
            ToggleRow(title: "Auto Daily Quests", hint: "Finishes daily quests and claims them. Can use Lucky and Speed Potions, "
                      + "craft Fortune II or Haste I, and run the Basic Blessing obby. If potions run out and Auto Fishing is on, "
                      + "buys more at the fishing shop", isOn: $prefs.dailyqOn)
            Rule()
            ToggleRow(title: "Auto Fischl Shop", hint: "Buys from Fischl's daily shop once a day", isOn: $prefs.fischlOn)
            if prefs.fischlOn {
                ToggleRow(title: "VIP", hint: "Also buys the VIP card", isOn: $prefs.fishVip)
                ToggleRow(title: "VIP+", hint: "Also buys the two VIP+ cards. Only with VIP+ owned", isOn: $prefs.vipPlus)
                SettingRow(title: "Never Buy", hint: "Buys everything Fischl sells except these") { EmptyView() }
                NameChips(names: Fischl.ITEMS, picked: $prefs.fischlSkip)
                SettingRow(title: "Pay with Points", hint: "These cost dark points. The rest cost coins") { EmptyView() }
                NameChips(names: Fischl.ITEMS, picked: $prefs.fischlPoints)
            }
            Rule()
            ToggleRow(title: "Auto Obby Blessing", hint: "Runs the obby for the Basic Blessing on a timer", isOn: $prefs.blessOn)
            if prefs.blessOn {
                FieldRow(title: "Run Every", hint: "Minutes. The blessing takes about 2 minutes to come back", text: $prefs.blessEvery)
                SettingRow(title: "Only in These Biomes") { EmptyView() }
                BiomeChips(biomes: Discord.BIOME_COLOURS.map { $0.0 }.filter { !Discord.HALLOWEEN.contains($0) },
                           picked: Binding(get: { prefs.blessBiomes }, set: { now in
                               let added = now.subtracting(prefs.blessBiomes)
                               if let b = added.first, !Discord.pingsEveryone(b),
                                  !Alerts.sure("Obby blessing in \(b.pretty)", Potions.BLESS_WARN + "\n\nUse it in \(b.pretty)?") { return }
                               prefs.blessBiomes = now
                           }))
            }
        }
    }
}

/// Checkboxes for a set of names.
struct NameChips: View {
    let names: [String]
    @Binding var picked: Set<String>

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(names, id: \.self) { n in
                CheckChip(title: n, isOn: Binding(get: { picked.contains(n) },
                                                  set: { on in if on { picked.insert(n) } else { picked.remove(n) } }))
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

// MARK: - Discord and server

struct DiscordPage: View {
    @EnvironmentObject var macro: Macro
    @EnvironmentObject var prefs: Prefs
    @State private var health = Discord.Health.none

    var body: some View {
        VStack(spacing: 16) {
            Card(title: "Links") {
                LabelledField(title: "Discord Webhook", hint: "Sends biomes, merchants and Eden to this channel, with your server "
                              + "link. In Discord: channel settings, Integrations, Webhooks", text: $prefs.webhook, secure: true)
                SettingRow(title: "Send a test", hint: health.rawValue.isEmpty ? "Posts a test and shows Discord's answer" : health.rawValue) {
                    Button("Send a test") { macro.sendTest() }.glassButton().controlSize(.small)
                }
                Rule()
                LabelledField(title: "Private Server Link", hint: "Used to rejoin after a disconnect. Sent with every biome", text: $prefs.server)
            }
            BotCard()
            PingsCard()
            Card(title: "Summary") {
                ToggleRow(title: "Summary Messages", hint: "Discord message with run time, biome, fish and biomes seen", isOn: $prefs.summaryOn)
                if prefs.summaryOn {
                    FieldRow(title: "Send Every", hint: "Minutes between messages, while MMacro runs", text: $prefs.summaryMin)
                    ToggleRow(title: "Send to Webhook", hint: "Uses the webhook at the top of this page", isOn: $prefs.summaryHook)
                    ToggleRow(title: "Send to Discord Bot", hint: "To your DMs, or the channel set with /alerts", isOn: $prefs.summaryBot)
                }
            }
        }
        .task(id: prefs.webhook) {                               // checked again a moment after the last edit
            if prefs.webhook.trimmed.isEmpty { health = .none; return }
            health = .checking
            try? await Task.sleep(nanoseconds: 900_000_000)
            if Task.isCancelled { return }
            let url = prefs.webhook
            let got = await withCheckedContinuation { c in Discord.check(url) { c.resume(returning: $0) } }
            if !Task.isCancelled { health = got }
        }
    }
}

/// Your own bot: Start, Stop, screenshots, stats and settings from Discord.
struct BotCard: View {
    @EnvironmentObject var prefs: Prefs
    @ObservedObject private var bot = DiscordBot.shared

    private var colour: Color {
        switch bot.state {
        case .ok: Theme.Good
        case .bad: Theme.Bad
        default: Theme.Dim
        }
    }

    var body: some View {
        Card(title: "Discord Bot") {
            ToggleRow(title: "Discord Bot", hint: "Start, stop, screenshots, stats and settings from Discord. Type /help for every "
                      + "command. Works while MMacro is open", isOn: $prefs.botOn)
            if prefs.botOn {
                HStack(spacing: 6) {
                    Circle().fill(colour).frame(width: 7, height: 7)
                    Text(bot.text).font(.system(size: 12)).foregroundStyle(colour)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 4)
                LabelledField(title: "Bot Token", hint: "In the Discord Developer Portal: your app, Bot, Reset Token. Never share it. "
                              + "Kept in MMacro's settings on this Mac, never in a profile or a bug report", text: $prefs.botToken, secure: true)
                Rule()
                LabelledField(title: "Allowed Users", hint: "Discord user IDs, with commas between them. Empty: only the bot's owner",
                              text: $prefs.botOwner)
                Rule()
                ToggleRow(title: "Ping When Stuck", hint: "Pings with a picture and a Rejoin button when Roblox looks frozen for this "
                          + "many minutes", isOn: $prefs.botStuck)
                if prefs.botStuck { FieldRow(title: "Stuck Minutes", hint: "3 to 240", text: $prefs.botStuckMin) }
                Rule()
                VStack(alignment: .leading, spacing: 6) {
                    Text("To add the bot: open your app in the Developer Portal, then Installation. User Install: use it anywhere. "
                         + "For a server: tick Guild Install, add the scopes applications.commands and bot, then open the Install Link. "
                         + "If it asks for a code, turn off Requires OAuth2 Code Grant on the Bot page.")
                        .font(.system(size: 11)).foregroundStyle(Theme.Dim).fixedSize(horizontal: false, vertical: true)
                    Link("Open the Developer Portal", destination: URL(string: "https://discord.com/developers/applications")!)
                        .font(.system(size: 12)).foregroundStyle(Theme.Accent)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
            }
        }
    }
}

/// Who gets pinged when a biome starts or a merchant arrives.
struct PingsCard: View {
    @EnvironmentObject var prefs: Prefs
    @State private var open = false

    private var biomes: [String] { Discord.BIOME_COLOURS.map { $0.0 }.filter { !Discord.HALLOWEEN.contains($0) } }

    var body: some View {
        Card(title: "Pings") {
            Text("When a biome starts or a merchant arrives. Message: sends without a ping. Off: sends nothing. Default pings @everyone "
                 + "only for Glitched, Dreamspace and Cyberspace, and those can't be turned off.")
                .font(.system(size: 11)).foregroundStyle(Theme.Dim).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18).padding(.vertical, 4)
            ForEach(Stats.MERCHANTS, id: \.self) { m in
                PingRow(name: m, mode: Binding(get: { prefs.merchantPings[m] ?? "" }, set: { prefs.merchantPings[m] = $0.isEmpty ? nil : $0 }))
            }
            DisclosureGroup("Biomes", isExpanded: $open) {
                ForEach(biomes, id: \.self) { b in
                    PingRow(name: b.pretty, mode: Binding(get: { prefs.biomePings[b] ?? "" }, set: { prefs.biomePings[b] = $0.isEmpty ? nil : $0 }),
                            canBeOff: !Discord.pingsEveryone(b))
                }
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            Text("Pick who: type Discord user IDs, separated by commas. For a role, put & in front, like &123456789012345678. To get an "
                 + "ID: turn on Developer Mode in Discord, right-click the user or role, Copy ID.")
                .font(.system(size: 11)).foregroundStyle(Theme.Dim).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18).padding(.bottom, 6)
        }
    }
}

struct PingRow: View {
    let name: String
    @Binding var mode: String
    var canBeOff = true
    @State private var ids = false

    private static let MODES = ["", "post", "everyone", "off"]
    private var picking: Bool { ids || !PingRow.MODES.contains(mode) }

    var body: some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 12)).foregroundStyle(Theme.Text)
            Spacer()
            if picking {
                TextField("User ID, or & and a role ID", text: Binding(get: { PingRow.MODES.contains(mode) ? "" : mode }, set: { mode = $0 }))
                    .textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced)).frame(width: 220)
            }
            Picker("", selection: Binding(get: { picking ? "ids" : mode }, set: { v in
                ids = v == "ids"
                if v == "ids" { if PingRow.MODES.contains(mode) { mode = "" } } else { mode = v }
            })) {
                Text("Default").tag("")
                Text("Message").tag("post")
                Text("@everyone").tag("everyone")
                Text("Pick who").tag("ids")
                if canBeOff { Text("Off").tag("off") }
            }
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 3)
    }
}

// MARK: - Report a bug

struct ReportPage: View {
    @EnvironmentObject var macro: Macro
    @State private var wrong = ""
    @State private var said = ""
    @State private var bad = false
    @State private var saving = false

    var body: some View {
        Card(title: "Problem") {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $wrong)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 120)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.25)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.Edge))
                Text("Saves a zip with your words, MMacro's version, the screen size, logs and settings. Links, webhooks, tokens, IDs and "
                     + "your user name are taken out. Nothing is sent: post the file yourself where you want help, and say it is the Mac "
                     + "port, since Manas makes the Windows version.")
                    .font(.system(size: 11)).foregroundStyle(Theme.Dim).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(saving ? "Saving..." : "Save report") { save() }.glassButton().disabled(saving)
                    Button("Open logs") { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.logFile)) }.glassButton()
                    if !said.isEmpty {
                        Text(said).font(.system(size: 11)).foregroundStyle(bad ? Theme.Bad : Theme.Good)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    private func save() {
        saving = true
        let text = wrong, facts = macro.deviceLine()
        DispatchQueue.global().async {
            let got = Result { try BugReport.make(text, facts: facts) }
            DispatchQueue.main.async {
                saving = false
                switch got {
                case .success(let path):
                    (said, bad, wrong) = ("Saved as \((path as NSString).lastPathComponent)", false, "")
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                case .failure(let e): (said, bad) = ("\(e)", true)
                }
            }
        }
    }
}
