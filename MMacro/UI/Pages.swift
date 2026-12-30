import SwiftUI

private func calibrate(_ ui: UIState, _ points: [(String, String)]? = nil) {
    guard let size = Roblox.windowSize() else {
        Alerts.info(Macro.TITLE, "Open Roblox first, then set the buttons.")
        return
    }
    if points == nil {
        let text: String
        if Points.storedSize(Points.Size(w: size.0, h: size.1)) != nil {
            let name = Points.NAMES[Points.Size(w: size.0, h: size.1)] ?? "a common size"
            text = "Roblox window is \(name) (\(size.0)x\(size.1)). MMacro already knows every button spot at this size."
        } else {
            text = "Roblox window is \(size.0)x\(size.1). MMacro works out the button spots at this size, so a click could miss. "
                + "If Roblox is not full screen, MMacro changes its size when it starts."
        }
        if !Alerts.sure("Set buttons", "Most players should not change this.\n\n\(text)\n\nSet the buttons yourself anyway?") { return }
    }
    ui.cal = CalRequest(points: points)
}

// MARK: - Macro

struct MacroPage: View {
    @EnvironmentObject var macro: Macro
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var ui: UIState
    @FocusState private var auraFocus: Bool
    @State private var pressing = false

    var body: some View {
        VStack(spacing: 16) {
            BackgroundCard()
            Card(title: "Staying in the game") {
                ToggleRow(title: "Background mode", hint: "Keeps Roblox on another display. MMacro brings it forward for each "
                          + "burst of input, then gives your app focus back. Move the Roblox window there first",
                          isOn: $prefs.backgroundOn)
                Rule()
                ToggleRow(title: "Anti-AFK", hint: "Jumps every 5 minutes so Roblox does not kick for idling", isOn: $prefs.antiAfk)
                Rule()
                SettingRow(title: "Auto Reconnect", hint: "Rejoins your private server after a disconnect") {
                    HStack {
                        Button("Set Play button") { calibrate(ui, Game.PLAY_POINT) }.glassButton().controlSize(.small)
                        Toggle("", isOn: $prefs.autoReconnect).labelsHidden().toggleStyle(.switch).tint(Theme.Accent)
                    }
                }
                Rule()
                ToggleRow(title: "Rejoin Through Browser", hint: "For when Auto Reconnect can't open Roblox",
                          isOn: $prefs.rejoinBrowser)
            }
            Card(title: "Auras") {
                SettingRow(title: "Clip Rare Auras", hint: "Saves a video when a rare aura is rolled") {
                    HStack {
                        Button("Clips") { macro.openClips() }.glassButton().controlSize(.small)
                        Toggle("", isOn: $prefs.clipOn).labelsHidden().toggleStyle(.switch).tint(Theme.Accent)
                    }
                }
                if prefs.clipOn { clipOptions }
                Rule()
                SettingRow(title: "Auto Equip Aura", hint: "Puts the chosen aura back on after a new roll") {
                    Toggle("", isOn: $prefs.equipOn).labelsHidden().toggleStyle(.switch).tint(Theme.Accent)
                }
                if prefs.equipOn {
                    HStack(spacing: 8) {
                        TextField("Aura name", text: $prefs.equipName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 210)
                            .focused($auraFocus)
                            .onSubmit { macro.correctAura() }
                        Text(macro.equipHint).font(.system(size: 11))
                            .foregroundStyle(macro.equipHint.hasPrefix("No") ? Theme.Bad : Theme.Dim)
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                    .onChange(of: auraFocus) { _, focused in if !focused { macro.correctAura() } }
                }
            }
            Card(title: "Speed and buttons") {
                SettingRow(title: "Speed", hint: "1.0x is normal. Left if the Mac lags, right to go faster. Above 1.4x only the mouse "
                           + "gets faster") {
                    SpeedSlider(speed: $prefs.speed)
                }
                Rule()
                SettingRow(title: "Fix Missed Clicks", hint: "Teaches MMacro where the buttons are. Only if it clicks the wrong place") {
                    Button("Set buttons") { calibrate(ui) }.glassButton().controlSize(.small)
                }
            }
            ProfilesCard()
        }
    }

    private var clipOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("from 1 in").font(.system(size: 11)).foregroundStyle(Theme.Dim)
                TextField("", text: $prefs.clipFrom)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 130)
                Text("quality").font(.system(size: 11)).foregroundStyle(Theme.Dim)
                Button(prefs.clipQuality) { nextQuality() }
                    .font(.system(size: 11, design: .monospaced))
                    .glassButton()
                    .controlSize(.small)
            }
            HStack(spacing: 8) {
                Toggle(isOn: $prefs.clipKeyOn) { Text("Own Recorder").font(.system(size: 11)).foregroundStyle(Theme.Dim) }
                    .toggleStyle(.checkbox)
                Button(pressing ? "press it now..." : prefs.clipKeys) {
                    pressing = true
                    macro.setClipKeys { _ in pressing = false }
                }
                .font(.system(size: 11, design: .monospaced))
                .glassButton()
                .controlSize(.small)
            }
            Text("Click the key box, then press the clip key (Esc cancels)").font(.system(size: 10)).foregroundStyle(Theme.Dim)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    private func nextQuality() {
        let names = Clipper.HEIGHTS.map { $0.0 }
        let i = names.firstIndex(of: prefs.clipQuality) ?? 0
        var q = names[(i + 1) % names.count]
        if (Clipper.height(q) ?? 0) > 1080 && !Alerts.sure(
            "Clip Quality", "Clips above 1080p can slow Roblox and MMacro on weaker Macs. At 4K they use up to 2 GB of memory."
                + "\n\nOnly helps with a big screen.\n\nUse \(q)?", yes: "Use \(q)", no: "Cancel") {
            q = names[0]
        }
        prefs.clipQuality = q
    }
}

// MARK: - Background mode

/// Roblox behind your windows: watched through a capture of its window, forward only for the moments it acts.
struct BackgroundCard: View {
    @EnvironmentObject var macro: Macro
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        Card(title: "Background mode") {
            ToggleRow(title: "Background mode", hint: "Use your Mac while it runs: Roblox stays behind your windows and only "
                      + "comes forward for the moment it presses or clicks, after a pause in your typing. Then your app and "
                      + "your pointer come back", isOn: $prefs.bgOn)
            if prefs.bgOn {
                VStack(alignment: .leading, spacing: 4) {
                    line("Keep Roblox in a window (not full screen) on the same desktop as your apps, and don't minimise it")
                    line("Fishing takes the front most often: for every cast and every fish it reels")
                    line("Your typing is never cut into: it waits for a pause first, at most \(Int(Background.WAIT_S)) seconds")
                    if macro.running {
                        line("Changes apply from the next Start", dim: false)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }
        }
    }

    private func line(_ t: String, dim: Bool = true) -> some View {
        Label(t, systemImage: dim ? "info.circle" : "arrow.clockwise")
            .font(.system(size: 11))
            .foregroundStyle(dim ? Theme.Dim : Theme.Accent)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Biome chips: none picked can mean every biome (the hint says which).
struct BiomeChips: View {
    let biomes: [String]
    @Binding var picked: Set<String>

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(biomes, id: \.self) { b in
                CheckChip(title: b.pretty, isOn: Binding(get: { picked.contains(b) },
                                                         set: { on in if on { picked.insert(b) } else { picked.remove(b) } }))
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

// MARK: - Items

struct ItemsPage: View {
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        VStack(spacing: 16) {
            Card(title: "On a timer") {
                ToggleRow(title: "Auto SC + BR", hint: "Uses a Strange Controller and Biome Randomizer when ready. Skips biomes Auto Potions uses", isOn: $prefs.autoItems)
                Rule()
                SettingRow(title: "Biomes to Skip", hint: prefs.holdBiomes.isEmpty ? "No SC, BR or Biome Selector in these"
                           : Discord.BIOME_COLOURS.map { $0.0 }.filter { prefs.holdBiomes.contains($0) }.map { $0.pretty }
                               .joined(separator: ", ")) {
                    Menu("Biomes") {
                        ForEach(Discord.BIOME_COLOURS.map { $0.0 }.filter { $0 != "NORMAL" && !Discord.HALLOWEEN.contains($0) },
                                id: \.self) { b in
                            Button {
                                if prefs.holdBiomes.contains(b) { prefs.holdBiomes.remove(b) } else { prefs.holdBiomes.insert(b) }
                            } label: {
                                if prefs.holdBiomes.contains(b) { Label(b.pretty, systemImage: "checkmark") } else { Text(b.pretty) }
                            }
                        }
                    }
                    .fixedSize()
                }
                Rule()
                ToggleRow(title: "Auto Biome Selector", hint: "Uses the Biome Selector every hour for the picked biome", isOn: $prefs.selectorOn)
                if prefs.selectorOn {
                    SettingRow(title: "Biome") {
                        Menu(prefs.selectorPick.pretty) {
                            ForEach(Selector.ORDER, id: \.0) { entry in
                                Button {
                                    prefs.selectorPick = entry.0
                                } label: {
                                    if prefs.selectorPick == entry.0 {
                                        Label("\(entry.0.pretty)   \(entry.1)", systemImage: "checkmark")
                                    } else {
                                        Text("\(entry.0.pretty)   \(entry.1)")
                                    }
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            Card(title: "When a biome starts") {
                ToggleRow(title: "Auto Potions", hint: "Uses picked potions when a biome starts, from the top down", isOn: $prefs.popOn)
                if prefs.popOn { popList }
            }
            CraftCard()
            DailyCard()
            ChaliceCard()
            QuestCard()
        }
    }

    private var popList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($prefs.popSets) { $group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(group.biome.pretty).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Text)
                        Spacer()
                        Menu("Add potion") {
                            ForEach(Potions.POP.filter { p in !group.items.contains { $0.name == p } }, id: \.self) { p in
                                Button(p) {
                                    if p == Potions.BLESSING && !Discord.pingsEveryone(group.biome)
                                        && !Alerts.sure("Obby blessing in \(group.biome.pretty)", Potions.BLESS_WARN
                                                        + "\n\nUse it in \(group.biome.pretty)?") { return }
                                    group.items.append(PopItem(name: p, amount: "1"))
                                }
                            }
                        }
                        .fixedSize()
                        .controlSize(.small)
                        Button {
                            let b = group.biome
                            prefs.popSets.removeAll { $0.biome == b }
                        } label: { Image(systemName: "xmark") }
                            .glassButton()
                            .controlSize(.small)
                    }
                    ForEach($group.items) { $item in
                        HStack(spacing: 6) {
                            Text(item.name).font(.system(size: 12)).foregroundStyle(Theme.Accent)
                            Spacer()
                            Text(item.name == Potions.BLESSING ? "1 = on, 0 = off" : "Amount").font(.system(size: 10)).foregroundStyle(Theme.Dim)
                            TextField("", text: $item.amount)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.center)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 52)
                            Button {
                                let n = item.name
                                if let i = group.items.firstIndex(where: { $0.name == n }), i > 0 { group.items.swapAt(i, i - 1) }
                            } label: { Image(systemName: "arrow.up") }
                                .glassButton()
                                .controlSize(.mini)
                                .help("Use this one earlier")
                            Button {
                                let n = item.name
                                group.items.removeAll { $0.name == n }
                            } label: { Image(systemName: "xmark") }
                                .glassButton()
                                .controlSize(.mini)
                        }
                        .padding(.leading, 12)
                    }
                }
                .padding(10)
                .glassCard(radius: 12)
            }
            Menu("Add biome") {
                ForEach(Discord.BIOME_COLOURS.map { $0.0 }.filter { b in b != "NORMAL" && !prefs.popSets.contains { $0.biome == b } },
                        id: \.self) { b in
                    Button(b.pretty) { prefs.popSets.append(PopBiome(biome: b, items: [])) }
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }
}

// MARK: - Fishing

struct FishingPage: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var ui: UIState
    @State private var paths = FishingPaths.Status()

    var body: some View {
        VStack(spacing: 16) {
            if prefs.edenOn {
                Text("Eden Detector is on, so fishing stays off. Turn it off in Merchants and Eden first.")
                    .font(.system(size: 12)).foregroundStyle(Theme.Bad)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .glassCard(radius: 12, tint: Theme.Bad)
            }
            Card(title: "Walking") {
                ToggleRow(title: "VIP", hint: "For the VIP game pass: faster walks. Keep off without it. VIP+ alone does not count",
                          isOn: $prefs.fishVip)
                Rule()
                ToggleRow(title: "Abyssal Hunter Walks", hint: "Worn for walks to Stella, Lime, Jake and the obby. All but the obby "
                          + "need VIP", isOn: $prefs.walkAbyssal)
                Rule()
                SettingRow(title: "Fishing buttons", hint: "Only needed if a click misses the bar or the shop") {
                    Button("Set buttons") { calibrate(ui) }.glassButton().controlSize(.small)
                }
            }
            Card(title: "Selling") {
                ToggleRow(title: "Sell When Bag Is Full", hint: "Sells when the game says the bag is full", isOn: $prefs.fishFullCheck)
                Rule()
                FieldRow(title: "Sell After", hint: "Fish caught before selling. 0 = off. Not used with Sell When Bag Is Full",
                         text: $prefs.fishSell, disabled: prefs.fishFullCheck)
                Rule()
                ToggleRow(title: "Sell All Fish", hint: "Sells every fish in the bag", isOn: $prefs.fishSellAll)
                Rule()
                FieldRow(title: "Types of Fish to Sell", hint: "Different fish sold each time. Not used with Sell All Fish", text: $prefs.fishSellAmount,
                         disabled: prefs.fishSellAll)
            }
            FishShopCard()
            Card(title: "Walk paths") {
                Text("Your own walks from AutoHotkey scripts, one file each. Without one, MMacro walks its own way. "
                     + "Used from the next Start")
                    .font(.system(size: 11)).foregroundStyle(Theme.Dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.vertical, 4)
                pathRow("fish", "Fish path", "Spawn to the fishing spot", from: paths.fishFrom, n: paths.fishSteps)
                Rule()
                pathRow("sell", "Sell path", "Spawn to the shop. Put ; SELL where it sells, then the walk back to the spot "
                        + "(or it uses the fish path)", from: paths.sellFrom, n: paths.sellSteps)
                if let e = paths.error {
                    Text(e).font(.system(size: 11)).foregroundStyle(Theme.Bad).padding(.horizontal, 18).padding(.bottom, 6)
                }
            }
        }
        .onAppear { paths = FishingPaths.status() }
    }

    private func pathRow(_ part: String, _ title: String, _ hint: String, from: String, n: Int) -> some View {
        SettingRow(title: title, hint: hint) {
            HStack(spacing: 6) {
                Text(from.isEmpty ? "Built-in" : from)
                    .font(.system(size: 11)).foregroundStyle(from.isEmpty ? Theme.Dim : Theme.Accent)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 140, alignment: .trailing)
                    .help(from.isEmpty ? "" : "\(n) key press\(n == 1 ? "" : "es")")
                Button("Import .ahk") { importPath(part) }.glassButton().controlSize(.small)
                if !from.isEmpty {
                    Button("Use built-in") {
                        FishingPaths.clearPart(part)
                        paths = FishingPaths.status()
                    }
                    .glassButton().controlSize(.small)
                }
            }
        }
    }

    private func importPath(_ part: String) {
        let panel = NSOpenPanel()
        panel.title = part == "fish" ? "Fish path: spawn to the fishing spot" : "Sell path: spawn to the shop"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.init(filenameExtension: "ahk") ?? .plainText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let r = FishingPaths.importPart(url, part)
        paths = FishingPaths.status()
        let notes = r.notes.isEmpty ? "" : "\n\n" + r.notes.joined(separator: "\n")
        if r.ok {
            Toast.shared.show(r.msg, colour: Theme.good, ms: 4000)
            if !r.notes.isEmpty { Alerts.info(title(part), r.msg + notes) }
        } else {
            Alerts.warn(title(part), r.msg + notes)
        }
    }

    private func title(_ part: String) -> String { part == "fish" ? "Fish path" : "Sell path" }
}

/// Flarg's auto-buy list: each item once per restock; empty Amount buys all there are.
struct FishShopCard: View {
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        Card(title: "Fishing shop") {
            ToggleRow(title: "Auto buy", hint: "Buys the items below from Flarg once per restock", isOn: $prefs.fishShopOn)
            Text("Leave Amount empty to buy all there are. Heavenly Potion, Warp Potion and Potion of Bound buy their daily amount")
                .font(.system(size: 11)).foregroundStyle(Theme.Dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18).padding(.bottom, 4)
            VStack(alignment: .leading, spacing: 4) {
                if prefs.fishShop.isEmpty {
                    Text("Nothing on the list yet").font(.system(size: 12)).foregroundStyle(Theme.Dim)
                }
                ForEach($prefs.fishShop) { $item in
                    HStack(spacing: 6) {
                        Text(item.name).font(.system(size: 12)).foregroundStyle(Theme.Accent)
                        Spacer()
                        if let d = Fishing.DAILY[item.name] {
                            Text("\(d) a day").font(.system(size: 11)).foregroundStyle(Theme.Dim)
                        } else {
                            Text("Amount").font(.system(size: 10)).foregroundStyle(Theme.Dim)
                            TextField("all", text: $item.qty)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.center)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 70)
                                .onSubmit { check(item.name) }
                        }
                        Button {
                            let n = item.name
                            prefs.fishShop.removeAll { $0.name == n }
                        } label: { Image(systemName: "xmark") }
                            .glassButton()
                            .controlSize(.mini)
                            .help("Remove")
                    }
                }
                Menu("Add an item") {
                    ForEach(Fishing.SHOP_ITEMS.filter { n in !prefs.fishShop.contains { $0.name == n } }, id: \.self) { n in
                        Button(n) { prefs.fishShop.append(BuyItem(name: n, qty: "")) }
                    }
                }
                .fixedSize()
                .controlSize(.small)
                .padding(.top, 4)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
        }
    }

    /// Amounts are 1 to MOST_WANTED or empty; over 1000 asks first.
    private func check(_ name: String) {
        guard let i = prefs.fishShop.firstIndex(where: { $0.name == name }) else { return }
        let t = prefs.fishShop[i].qty.trimmed.replacingOccurrences(of: ",", with: "")
        if t.isEmpty { return }
        guard let q = Int(t), q >= 1, q <= Fishing.MOST_WANTED else {
            prefs.fishShop[i].qty = ""
            Toast.shared.show("Amount is 1 to \(Fishing.MOST_WANTED.formatted()), or empty for all", colour: Theme.bad, ms: 4000)
            return
        }
        if q > 1000 && !Alerts.confirm("Buy over 1000?", "Buy \(q.formatted()) \(name)?", yes: "Buy \(q.formatted())", no: "Cancel") {
            prefs.fishShop[i].qty = ""
            return
        }
        prefs.fishShop[i].qty = String(q)
    }
}

// MARK: - Merchant

struct MerchantPage: View {
    @EnvironmentObject var prefs: Prefs
    @State private var newItem = ""

    /// The merchant whose list is on show (an old setting could name one that's gone).
    private var merchant: String { Prefs.MERCHANTS.contains(prefs.buyFor) ? prefs.buyFor : Prefs.MERCHANTS[0] }

    /// That merchant's buy list, editable in place.
    private var buyList: Binding<[BuyItem]> {
        Binding(get: { prefs.buyLists[merchant] ?? [] },
                set: { prefs.buyLists[merchant] = $0 })
    }

    /// The list the items go to and come off.
    private var chosen: [BuyItem] { buyList.wrappedValue }

    var body: some View {
        VStack(spacing: 16) {
            merchants
            EdenPage()
        }
    }

    private var merchants: some View {
        Card(title: "Merchants") {
            ToggleRow(title: "Merchant Detection", hint: "Discord message when a merchant arrives", isOn: $prefs.merchantOn)
            Rule()
            ToggleRow(title: "Auto Merchant Buying", hint: "Teleports to the merchant and buys the items below. Needs Merchant Detection",
                      isOn: $prefs.collectOn)
            Rule()
            HStack(spacing: 12) {
                Text("Buy From").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
                Spacer()
                ForEach(Prefs.MERCHANTS, id: \.self) { m in
                    CheckChip(title: m, isOn: Binding(get: { prefs.collectFrom.contains(m) },
                                                      set: { on in if on { prefs.collectFrom.insert(m) } else { prefs.collectFrom.remove(m) } }))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            Rule()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Items to Buy").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
                    Menu(merchant) {
                        ForEach(Prefs.MERCHANTS, id: \.self) { m in
                            Button {
                                prefs.buyFor = m
                            } label: {
                                if m == merchant {
                                    Label("\(m)   \(prefs.buyLists[m]?.count ?? 0) items", systemImage: "checkmark")
                                } else {
                                    Text("\(m)   \(prefs.buyLists[m]?.count ?? 0) items")
                                }
                            }
                        }
                    }
                    .fixedSize()
                    .controlSize(.small)
                    Spacer()
                    if !chosen.isEmpty {
                        Text("\(chosen.count) chosen").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Accent)
                    }
                }
                Text("Each merchant has its own list. Empty Amount buys all they have")
                    .font(.system(size: 11)).foregroundStyle(Theme.Dim)
                HStack(spacing: 6) {
                    TextField("Item name", text: $newItem).textFieldStyle(.roundedBorder).onSubmit { add() }
                    Menu("List") {
                        ForEach(Merchant.KNOWN_ITEMS.filter { n in !chosen.contains { $0.name == n } }, id: \.self) { n in
                            Button(n) {
                                newItem = n
                                add()
                            }
                        }
                    }
                    .fixedSize()
                    if let presets = Merchant.PRESETS[merchant] {
                        Menu("Preset") {
                            ForEach(presets, id: \.0) { p in
                                Button("\(p.0)   \(p.1.count) items") { usePreset(p.0, p.1) }
                            }
                        }
                        .fixedSize()
                    }
                    Button("Add") { add() }.glassButton()
                }
                ForEach(buyList) { $item in
                    HStack(spacing: 6) {
                        Text(item.name).font(.system(size: 12)).foregroundStyle(Theme.Accent)
                        Spacer()
                        Text("Amount").font(.system(size: 10)).foregroundStyle(Theme.Dim)
                        TextField("", text: $item.qty)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 52)
                        Button {
                            remove(item.name)
                        } label: { Image(systemName: "xmark") }
                            .glassButton()
                            .controlSize(.mini)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    private func add() {
        let typed = newItem.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if typed.isEmpty { return }
        var name = Merchant.listName(typed)                 // 'fortune 2' -> Fortune II
        var now = chosen
        if let hit = now.first(where: { $0.name.lowercased() == name.lowercased() }) { name = hit.name }
        if !now.contains(where: { $0.name == name }) { now.append(BuyItem(name: name, qty: "")) }
        buyList.wrappedValue = now
        newItem = ""
    }

    /// A preset replaces this merchant's list.
    private func usePreset(_ name: String, _ items: [String]) {
        if !chosen.isEmpty && !Alerts.confirm("Load preset", "Replace \(merchant)'s list with \(name)?", yes: "Replace", no: "Cancel") {
            return
        }
        buyList.wrappedValue = items.map { BuyItem(name: $0, qty: "") }
    }

    private func remove(_ name: String) {
        var now = chosen
        now.removeAll { $0.name == name }
        buyList.wrappedValue = now
    }
}

// MARK: - Eden

struct EdenPage: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var ui: UIState

    var body: some View {
        Card(title: "Eden") {
            ToggleRow(title: "Eden Detector", hint: "Discord message when Eden shows up", isOn: $prefs.edenOn)
            Rule()
            SettingRow(title: "Walk to Eden", hint: "Set the Contract button only if its click misses") {
                HStack {
                    Button("Set button") { calibrate(ui, Eden.POINTS) }.glassButton().controlSize(.small)
                    Toggle("", isOn: $prefs.edenPath).labelsHidden().toggleStyle(.switch).tint(Theme.Accent)
                }
            }
            Rule()
            ToggleRow(title: "Record Eden", hint: "Saves a 60 second video of Eden", isOn: $prefs.edenRecord)
            Rule()
            SettingRow(title: "Leave limbo in", hint: "Resets to the main world to roll in these biomes, goes back to limbo "
                       + "after the biome ends") { EmptyView() }
            BiomeChips(biomes: Discord.BIOME_COLOURS.map { $0.0 }.filter { $0 != "NORMAL" && !Discord.HALLOWEEN.contains($0) },
                       picked: $prefs.edenLeave)
            Rule()
            LabelledField(title: "Discord Ping", hint: "Discord user ID pinged when Eden shows up", text: $prefs.edenPing)
        }
    }
}

// MARK: - Credits

struct CreditsPage: View {
    @EnvironmentObject var macro: Macro

    var body: some View {
        Card {
            person("axolotl", "Manas", ["Solo developer and creator of MMacro"], link: true)
            Rule()
            person("coteab", "@criticize.", ["Fishing logic from Coteab",
                                             "took like 2% but he wants to aurafarm so hes on here now ig"])
            Rule()
            person("spacedev", "Spacedev", ["Ported MMacro to macOS"])
            Rule()
            VStack(alignment: .leading, spacing: 4) {
                Text("Testers").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
                Text(Discord.TESTERS.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Theme.Dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            Rule()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("macOS port v\(Macro.VERSION)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Text)
                    Text(macro.updateNote.isEmpty ? "Settings, logs and clips live in Application Support/MMacro" : macro.updateNote)
                        .font(.system(size: 11)).foregroundStyle(Theme.Dim)
                }
                Spacer()
                Button("Open folder") { macro.openAppFolder() }.glassButton().controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
    }

    private func person(_ image: String, _ name: String, _ lines: [String], link: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(image)
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Text)
                    if link, let u = URL(string: Discord.INVITE) {
                        Link(Discord.INVITE.components(separatedBy: "//").last ?? Discord.INVITE, destination: u)
                            .font(.system(size: 12)).foregroundStyle(Theme.Accent)
                    }
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { pair in
                    Text(pair.element).font(.system(size: pair.offset == 0 ? 12 : 9)).foregroundStyle(Theme.Dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}

// MARK: - PC speed

/// 0.4x (Potato) to 4x (Max), 1x being Normal.
struct SpeedSlider: View {
    @Binding var speed: Double
    private let marks: [(Double, String)] = [(0.4, "Potato"), (4.0, "Max")]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 0) {
                Slider(value: $speed, in: 0.4...4.0, step: 0.1).tint(Theme.Accent)
                GeometryReader { geo in
                    ForEach(marks, id: \.0) { m in
                        Text(m.1).font(.system(size: 8)).foregroundStyle(Theme.Dim).fixedSize()
                            .position(x: max(14, min(geo.size.width - 14, geo.size.width * (m.0 - 0.4) / 3.6)), y: 5)
                    }
                }
                .frame(height: 12)
            }
            .frame(width: 190)
            Text(String(format: "%.1fx", speed))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.Accent)
                .frame(width: 40)
                .padding(.vertical, 2)
                .glassCapsule()
        }
    }
}

// MARK: - Crafting and Memory Match

struct CraftCard: View {
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        Card(title: "Crafting") {
            ToggleRow(title: "Auto Heavenly Potion",
                      hint: "Turns the recipe's Auto on at Stella's cauldron once. With Buy Lucky Potions on, buys "
                        + "\(Macro.CRAFT_LUCKIES) Lucky Potions at Flarg after each one is crafted", isOn: $prefs.craftHp)
            if prefs.craftHp {
                ToggleRow(title: "Buy Lucky Potions", hint: "After each Heavenly Potion, walks to Flarg and buys the next lot. "
                          + "Off: the cauldron uses the Lucky Potions already in your bag, and Auto fishing is not needed",
                          isOn: $prefs.craftBuyLucky)
            }
            Rule()
            ToggleRow(title: "Auto Craft", hint: "Crafts picked items at Stella's cauldron, one by one", isOn: $prefs.craftOn)
            if prefs.craftOn {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Items to Craft").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Text)
                        Spacer()
                        Menu("Add item") {
                            ForEach(Crafter.CRAFTABLE.filter { !prefs.craftNames.contains($0) }, id: \.self) { n in
                                Button(n) { prefs.craftNames.append(n) }
                            }
                        }
                        .fixedSize()
                        .controlSize(.small)
                    }
                    ForEach(prefs.craftNames, id: \.self) { name in
                        HStack {
                            Text(name).font(.system(size: 12)).foregroundStyle(Theme.Accent)
                            Spacer()
                            Button { prefs.craftNames.removeAll { $0 == name } } label: { Image(systemName: "xmark") }
                                .glassButton()
                                .controlSize(.mini)
                        }
                        .padding(.leading, 12)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                FieldRow(title: "Time per Item", hint: "Minutes before the next item", text: $prefs.craftEvery)
                ToggleRow(title: "Refill After Crafting",
                          hint: "Adds all ingredients again right after each craft",
                          isOn: $prefs.craftReadd)
            }
        }
    }
}

/// Click the Memory Match rewards not worth a pair; they turn red.
struct SkipPicker: View {
    @EnvironmentObject var prefs: Prefs
    @Environment(\.dismiss) private var dismiss
    @State private var before: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Click rewards to skip (red). Skipped ones are never paired on purpose. All others are matched")
                .font(.system(size: 11)).foregroundStyle(Theme.Dim).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 8), count: 5), spacing: 8) {
                    ForEach(MemoryMatch.REWARDS, id: \.self) { name in
                        let skipped = prefs.memorySkip.contains(name)
                        Button {
                            if skipped { prefs.memorySkip.remove(name) } else { prefs.memorySkip.insert(name) }
                        } label: {
                            VStack(spacing: 4) {
                                Image(MemoryMatch.assetName(name)).resizable().interpolation(.high).scaledToFit()
                                    .frame(height: 56)
                                Text(name).font(.system(size: 9)).foregroundStyle(Theme.Text).lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(width: 96, height: 92)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.25)))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(skipped ? Theme.Bad : Theme.Edge, lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { done() }.glassButton(prominent: true).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 600, height: 520)
        .onAppear { before = prefs.memorySkip }
    }

    private func done() {
        dismiss()
        let now = prefs.memorySkip
        if !now.isEmpty && now != before {
            Alerts.info("Rewards to Skip", "Memory Match will SKIP these rewards:\n\n\(now.sorted().joined(separator: "\n"))\n\n"
                        + "MMacro tries to match all the others.")
        }
    }
}

// MARK: - Quest Board and Chalice

struct QuestCard: View {
    @EnvironmentObject var prefs: Prefs
    @State private var picking = false
    static let HINTS = ["fishing": "Only finish with Auto Fishing on",
                        "delivery": "Walks over to hand in the item. Dismissed if not owned",
                        "resonance": "Walks to the Grail when its biome starts. Gives the item",
                        "player": "Joins a public server. Fights with the aura below until done, 30 minutes at most"]

    var body: some View {
        Card(title: "Memory Match and Quest Board") {
            ToggleRow(title: "Auto Memory Match", hint: "Plays every 12 hours, when ready", isOn: $prefs.memoryOn)
            if prefs.memoryOn {
                SettingRow(title: "Rewards to Skip", hint: prefs.memorySkip.isEmpty ? "Tries to match the rest"
                           : "\(prefs.memorySkip.count) skipped") {
                    Button("Pick") { picking = true }.glassButton().controlSize(.small)
                }
            }
            Rule()
            ToggleRow(title: "Auto Quest Board", hint: "Takes, finishes and claims quests. Pick which below", isOn: $prefs.questOn)
            if prefs.questOn {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(QuestBoard.KINDS, id: \.0) { kind in
                        VStack(alignment: .leading, spacing: 1) {
                            CheckChip(title: kind.1, isOn: Binding(
                                get: { prefs.questKinds.contains(kind.0) },
                                set: { on in if on { prefs.questKinds.insert(kind.0) } else { prefs.questKinds.remove(kind.0) } }))
                            if let hint = QuestCard.HINTS[kind.0] {
                                Text(hint).font(.system(size: 10)).foregroundStyle(Theme.Dim).padding(.leading, 20)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                if prefs.questKinds.contains("biome") {
                    SettingRow(title: "Breakthrough biomes", hint: "Only takes Biome Breakthrough quests for these. None picked: "
                               + "every biome") { EmptyView() }
                    BiomeChips(biomes: QuestBoard.BREAK_BIOMES, picked: $prefs.questBreakBiomes)
                }
                if prefs.questKinds.contains("resonance") {
                    SettingRow(title: "Resonance biomes", hint: "Only takes Resonance quests for these. None picked: "
                               + "every biome") { EmptyView() }
                    BiomeChips(biomes: QuestBoard.RES_BIOMES, picked: $prefs.questResBiomes)
                }
                ToggleRow(title: "Dismiss Other Quests", hint: "Removes quests not turned on, so new ones show. Off: keeps them on the board", isOn: $prefs.questDismiss)
                SettingRow(title: "Quests to Dismiss", hint: "Quest names with commas between them, like Give Warp Potion to Jake") {
                    HStack(spacing: 6) {
                        TextField("None", text: $prefs.questSkip).textFieldStyle(.roundedBorder).frame(width: 220)
                        Menu("Add") {
                            ForEach(QuestBoard.QUESTS.filter { !QuestBoard.skipList(prefs.questSkip).contains($0) }, id: \.self) { q in
                                Button(q) { addSkip(q) }
                            }
                        }
                        .fixedSize()
                        .controlSize(.small)
                    }
                }
                ToggleRow(title: "Visit cap", hint: "Waits at least this long between board visits, unless a quest is ready "
                          + "to claim", isOn: $prefs.questCapOn)
                if prefs.questCapOn {
                    FieldRow(title: "Minutes between visits", hint: "5 to 1440", text: $prefs.questCapMin)
                }
                if prefs.questKinds.contains("player") {
                    SettingRow(title: "Player Hunt Aura", hint: "Aura for fights in the public server. MMacro keeps using its skills") {
                        TextField("Aura name", text: $prefs.huntAura).textFieldStyle(.roundedBorder).frame(width: 160)
                    }
                }
            }
        }
        .sheet(isPresented: $picking) { SkipPicker() }
    }

    private func addSkip(_ q: String) {
        let now = prefs.questSkip.trimmed
        prefs.questSkip = now.isEmpty ? q : now + ", " + q
    }
}

struct ChaliceCard: View {
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        Card(title: "Grail") {
            ToggleRow(title: "Auto Chalice", hint: "Gives the biome's item to the Grail in each new biome for its boost", isOn: Binding(get: { prefs.chaliceOn }, set: { on in
                          prefs.chaliceOn = on && (prefs.chaliceOn || Alerts.sure("Auto Chalice", Chalice.WARN))
                      }))
            if prefs.chaliceOn {
                BiomeChips(biomes: Chalice.ORDER, picked: $prefs.chaliceBiomes)
                ChaliceLine()
            }
        }
    }
}

/// Biomes offered this hour, total luck and roll speed bonus, and time left.
struct ChaliceLine: View {
    @EnvironmentObject var macro: Macro

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let b = macro.chalice
            let left = b.left()
            Text(left > 0 ? "Boost: \(b.active.map { $0.pretty }.joined(separator: ", ")) · +\(Chalice.pct(b.luck())) luck, "
                 + "+\(Chalice.pct(b.speed())) roll speed · \(left / 60) min left" : "No Chalice boost running")
                .font(.system(size: 11)).foregroundStyle(left > 0 ? Theme.Accent : Theme.Dim)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
        }
    }
}

// MARK: - Profiles

/// Quick presets (Idle, Fishing, Eden) and named sets of settings.
struct ProfilesCard: View {
    @EnvironmentObject var macro: Macro
    @EnvironmentObject var prefs: Prefs
    @State private var names = Prefs.profileNames()
    @State private var newName = ""

    var body: some View {
        Card(title: "Profiles") {
            SettingRow(title: "Quick switch", hint: "Idle turns everything off except Anti-AFK, so you are never kicked for "
                       + "being away (it plays nothing). Fishing or Eden keeps Anti-AFK, reconnect and merchant detection on "
                       + "and turns that one on and the other off") {
                HStack(spacing: 6) {
                    ForEach(Prefs.PRESETS.map { $0.0 }, id: \.self) { n in
                        Button(n) { act { prefs.preset(n) } }.glassButton().controlSize(.small)
                    }
                }
            }
            Rule()
            SettingRow(title: "Profile", hint: "Every setting except the webhook, server link, pings, Discord bot and speed") {
                HStack(spacing: 6) {
                    Menu("Load") {
                        if names.isEmpty { Text("No profiles yet") }
                        ForEach(names, id: \.self) { n in Button(n) { act { _ = prefs.loadProfile(n) } } }
                    }
                    .fixedSize()
                    .disabled(names.isEmpty)
                    Menu("Delete") {
                        ForEach(names, id: \.self) { n in
                            Button(n, role: .destructive) {
                                prefs.deleteProfile(n)
                                names = Prefs.profileNames()
                            }
                        }
                    }
                    .fixedSize()
                    .disabled(names.isEmpty)
                }
            }
            HStack(spacing: 8) {
                TextField("New profile name", text: $newName).textFieldStyle(.roundedBorder)
                Button("Save as") {
                    if let why = prefs.saveProfile(newName) {
                        Alerts.warn("Profile not saved", why)
                    } else {
                        newName = ""
                        names = Prefs.profileNames()
                    }
                }
                .glassButton()
                .controlSize(.small)
                .disabled(newName.trimmed.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
        }
    }

    private func act(_ work: () -> Void) {
        if macro.running {
            Alerts.warn(Macro.TITLE, "Stop MMacro first.")
            return
        }
        work()
    }
}
