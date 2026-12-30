import Combine
import Foundation

struct PopItem: Identifiable, Equatable { var id: String { name }; let name: String; var amount: String }
struct PopBiome: Identifiable, Equatable { var id: String { biome }; let biome: String; var items: [PopItem] }
struct BuyItem: Identifiable, Equatable { var id: String { name }; let name: String; var qty: String }

/// Everything the window edits, saved shortly after edits stop (the Tk variables and remember()).
final class Prefs: ObservableObject {
    static let RUNE_BIOMES = ["PUMPKIN MOON", "GRAVEYARD"]
    static let POP_BIOMES = ["GLITCHED", "DREAMSPACE", "CYBERSPACE"]
    static let MERCHANTS = ["Jester", "Mari"]
    /// "Doesn't use in": no SC, BR or Biome Selector while one of these is on.
    static let HOLD_DEFAULT = Discord.RARE + ["THE RADIANT FOREST", "SINGULARITY"] + Array(Discord.CONCERTS.keys).sorted()
    static let QUEST_DEFAULT: Set<String> = ["aura", "biome", "meditation"]
    /// Settings a profile never changes: your links, ids and PC.
    static let KEEP: Set<String> = ["webhook_url", "private_server", "eden_ping", "pc_speed", "pc_speed_v", "profiles",
                                    "biome_pings", "merchant_pings"]
    static let MAX_PROFILES = 30, MAX_NAME = 30
    /// Built-in presets: only these switches change, the rest stay as they are.
    static let PRESETS: [(String, [String: Bool])] = [
        // Idle runs in the background: Anti-AFK is the only thing that touches Roblox
        ("Idle", ["anti_afk": true, "auto_reconnect": false, "merchant_on": false, "collect_on": false, "auto_items": false,
                  "fish_on": false, "eden_on": false, "quest_on": false, "craft_on": false, "craft_hp": false,
                  "memory_on": false, "fischl_on": false, "dailyq_on": false, "bless_on": false, "chalice_on": false, "selector_on": false, "pop_on": false, "equip_on": false,
                  "clip_on": false, "clip_key_on": false]),
        ("Fishing", ["anti_afk": true, "auto_reconnect": true, "merchant_on": true, "fish_on": true, "eden_on": false]),
        ("Eden", ["anti_afk": true, "auto_reconnect": true, "merchant_on": true, "eden_on": true, "fish_on": false]),
    ]
    // PC speed: the slider shows a speed (x), the run uses its pace (wait multiplier)
    static let SPEED_NORMAL = 1.2
    static let PACES: [String: Double] = ["normal": (1 / SPEED_NORMAL * 1000).rounded() / 1000, "potato": 2.0, "fast": 0.6]

    /// A pace from a saved number or name, kept to 0.2...2.0.
    static func paceOf(_ v: Any?) -> Double {
        let raw = (v as? String).flatMap { PACES[$0] } ?? (v as? NSNumber)?.doubleValue ?? PACES["normal"]!
        return (min(2.0, max(0.2, raw)) * 1000).rounded() / 1000
    }

    /// The slider's speed for a pace.
    static func shownSpeed(_ pace: Double) -> Double { (1 / (paceOf(pace) * SPEED_NORMAL) * 10).rounded() / 10 }

    // Macro tab
    @Published var backgroundOn = false       // Roblox on another display; MMacro takes focus for each burst, then gives it back
    @Published var antiAfk = true
    @Published var clipOn = false
    @Published var clipFrom = "1,000,000,000"
    @Published var clipQuality = "768p"
    @Published var clipKeyOn = false
    @Published var clipKeys = "Cmd+Shift+R"
    @Published var equipOn = false
    @Published var equipName = ""
    @Published var autoReconnect = false
    @Published var rejoinBrowser = false
    @Published var bgOn = false              // Background mode: Roblox behind your windows, forward only to act
    @Published var speed = 1.0               // PC speed slider: 0.4 (Potato) ... 1.0 (Normal) ... 4.0 (Max)
    @Published var webhook = ""
    @Published var server = ""
    // Discord: pings, the summary and your own bot
    @Published var biomePings: [String: String] = [:]      // biome -> "off", "post", "everyone" or ids (none = automatic)
    @Published var merchantPings: [String: String] = [:]
    @Published var summaryOn = false
    @Published var summaryMin = "60"
    @Published var summaryHook = true
    @Published var summaryBot = true
    @Published var botOn = false
    @Published var botToken = ""
    @Published var botOwner = ""
    @Published var botAlerts = "dm"          // "dm", "off" or a channel id
    @Published var botStuck = true
    @Published var botStuckMin = "10"
    // Items tab
    @Published var autoItems = false
    @Published var runeOn = false
    @Published var runeIn: Set<String> = Set(Prefs.RUNE_BIOMES)
    @Published var runeAfter = "0"
    @Published var selectorOn = false
    @Published var selectorPick = "HEAVEN"
    @Published var popOn = false
    @Published var popSets: [PopBiome] = []
    @Published var craftHp = false           // Auto Heavenly Potion
    @Published var craftOn = false           // Auto craft
    @Published var craftNames: [String] = ["Heavenly Potion"]
    @Published var craftEvery = "60"
    @Published var craftReadd = false
    @Published var craftBuyLucky = true      // Auto Heavenly Potion buys the next Lucky Potions at Flarg
    @Published var memoryOn = false
    @Published var memorySkip: Set<String> = []
    @Published var holdBiomes: Set<String> = Set(Prefs.HOLD_DEFAULT)
    @Published var questOn = false
    @Published var questKinds: Set<String> = Prefs.QUEST_DEFAULT
    @Published var questDismiss = false
    @Published var huntAura = ""
    @Published var questSkip = ""            // quests dismissed instead of done, comma-separated
    @Published var questBreakBiomes: Set<String> = []       // Biome Breakthrough only for these (none = all)
    @Published var questResBiomes: Set<String> = []         // Resonance only for these (none = all)
    @Published var questCapOn = false
    @Published var questCapMin = "30"
    @Published var chaliceOn = false
    @Published var chaliceBiomes: Set<String> = Set(Chalice.ORDER)
    @Published var rerollBeta = false
    @Published var fischlOn = false          // Fischl's daily shop
    @Published var fischlSkip: Set<String> = ["Oblivion Potion"]
    @Published var fischlPoints: Set<String> = []          // paid with Points instead of Coins
    @Published var dailyqOn = false          // Daily Quests
    @Published var blessOn = false           // Auto Obby Blessing
    @Published var blessEvery = "30"
    @Published var blessBiomes: Set<String> = Set(Discord.RARE)
    
    // Fishing tab
    @Published var fishOn = false
    @Published var fishVip = true
    @Published var vipPlus = false           // VIP+: two more cards in Fischl's shop
    @Published var walkAbyssal = false       // Abyssal Hunter worn for walks to Stella, Lime, Jake and the obby
    @Published var fishSell = "0"
    @Published var fishSellAll = true
    @Published var fishFullCheck = true
    @Published var fishSellAmount = "10"
    @Published var fishShopOn = false        // Flarg auto-buy
    @Published var fishShop: [BuyItem] = []  // qty "" = all there are
    // Merchant tab
    @Published var merchantOn = false
    @Published var collectOn = false
    @Published var collectFrom: Set<String> = Set(Prefs.MERCHANTS)
    @Published var buyLists: [String: [BuyItem]] = [:]     // one list per merchant
    @Published var buyFor = "Jester"                       // the list on show
    // Eden tab
    @Published var edenOn = false
    @Published var edenPath = true
    @Published var edenRecord = false
    @Published var edenPing = ""
    @Published var edenLeave: Set<String> = []   // back to spawn in these biomes, the crack again after

    private var bag = Set<AnyCancellable>()
    var loading = false

    init() {
        load()
        objectWillChange
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.save() }
            .store(in: &bag)
    }

    func load() {
        loading = true
        defer { loading = false }
        let cfg = Settings.load()
        backgroundOn = cfg.bool("background_on")
        antiAfk = cfg.bool("anti_afk")
        clipOn = cfg.bool("clip_on")
        clipFrom = cfg.string("clip_min", "1,000,000,000")
        let q = cfg.string("clip_quality")
        clipQuality = Clipper.height(q) != nil ? q : "768p"
        clipKeyOn = cfg.bool("clip_key_on")
        clipKeys = cfg.string("clip_keys").isEmpty ? "Cmd+Shift+R" : cfg.string("clip_keys")
        equipOn = cfg.bool("equip_on")
        equipName = cfg.string("equip_aura")
        autoReconnect = cfg.bool("auto_reconnect")
        rejoinBrowser = cfg.bool("rejoin_browser")
        bgOn = cfg.bool("bg_on")
        var saved: Any? = cfg["pc_speed"] ?? (cfg.bool("low_end") ? "potato" : "normal")
        if cfg.int("pc_speed_v") != 2 && Prefs.paceOf(saved) == 1.0 { saved = "normal" }     // old default: Normal now
        speed = Prefs.shownSpeed(Prefs.paceOf(saved))
        webhook = cfg.string("webhook_url")
        server = cfg.string("private_server")
        biomePings = cfg.dict("biome_pings") as? [String: String] ?? [:]
        merchantPings = cfg.dict("merchant_pings") as? [String: String] ?? [:]
        summaryOn = cfg.bool("summary_on")
        summaryMin = String(cfg.int("summary_min", 60))
        summaryHook = cfg["summary_hook"] as? Bool ?? true
        summaryBot = cfg["summary_bot"] as? Bool ?? true
        botOn = cfg.bool("bot_on")
        botToken = cfg.string("bot_token")
        botOwner = cfg.string("bot_owner")
        botAlerts = cfg.string("bot_alerts", "dm")
        botStuck = cfg["bot_stuck"] as? Bool ?? true
        botStuckMin = String(cfg.int("bot_stuck_min", 10))
        fischlOn = cfg.bool("fischl_on")
        fischlSkip = Set((cfg.strings("fischl_skip") ?? []).filter { Fischl.ITEMS.contains($0) })
        fischlPoints = Set((cfg.strings("fischl_points") ?? []).filter { Fischl.ITEMS.contains($0) })
        dailyqOn = cfg.bool("dailyq_on")
        blessOn = cfg.bool("bless_on")
        blessEvery = String(cfg.int("bless_every", 30))
        blessBiomes = Set(cfg.strings("bless_biomes") ?? Discord.RARE)
        vipPlus = cfg.bool("vip_plus")
        walkAbyssal = cfg.bool("walk_abyssal")
        autoItems = cfg.bool("auto_items")
        runeOn = cfg.bool("rune_on")
        runeIn = Set(cfg.strings("rune_biomes") ?? Prefs.RUNE_BIOMES)
        runeAfter = String(cfg.int("rune_after"))
        selectorOn = cfg.bool("selector_on")
        let sb = cfg.string("selector_biome")
        selectorPick = Selector.DRIVES[sb] != nil ? sb : "HEAVEN"
        popOn = cfg.bool("pop_on")
        popSets = Prefs.popFrom(cfg)
        craftHp = cfg.bool("craft_hp")
        craftOn = cfg.bool("craft_on") && !craftHp           // one or the other
        craftNames = cfg.string("craft_names", "Heavenly Potion").components(separatedBy: ",")
            .map { $0.trimmed }.filter { !$0.isEmpty }
        craftEvery = String(cfg.int("craft_every", 60))
        craftReadd = cfg.bool("craft_readd")
        craftBuyLucky = cfg["craft_buy_lucky"] as? Bool ?? true
        memoryOn = cfg.bool("memory_on")
        memorySkip = Set(cfg.strings("memory_skip") ?? [])
        holdBiomes = Set(cfg.strings("hold_biomes") ?? Prefs.HOLD_DEFAULT)
        questOn = cfg.bool("quest_on")
        questKinds = Set(cfg.strings("quest_kinds") ?? Array(Prefs.QUEST_DEFAULT))
        questDismiss = cfg.bool("quest_dismiss")
        huntAura = cfg.string("hunt_aura")
        questSkip = cfg.string("quest_skip")
        questBreakBiomes = Set((cfg.strings("quest_break_biomes") ?? []).filter { QuestBoard.BREAK_BIOMES.contains($0) })
        questResBiomes = Set((cfg.strings("quest_res_biomes") ?? []).filter { QuestBoard.RES_BIOMES.contains($0) })
        questCapOn = cfg.bool("quest_cap_on")
        questCapMin = String(cfg.int("quest_cap_min", 30))
        chaliceOn = cfg.bool("chalice_on")
        chaliceBiomes = Set((cfg.strings("chalice_biomes") ?? Chalice.ORDER).filter { Chalice.BOOST[$0] != nil })
        fishOn = cfg.bool("fish_on")
        fishVip = cfg.bool("fish_vip")
        fishSell = String(cfg.int("fish_sell"))
        fishSellAll = cfg.bool("fish_sell_all")
        fishFullCheck = cfg.bool("fish_full_check")
        fishSellAmount = String(cfg.int("fish_sell_amount", 10))
        fishShopOn = cfg.bool("fish_shop_on")
        let shop = cfg.dict("fish_shop") ?? [:]
        let shopOrder = Fishing.SHOP_ITEMS.filter { shop[$0] != nil } + shop.keys.sorted().filter { !Fishing.SHOP_ITEMS.contains($0) }
        fishShop = shopOrder.map { n in
            let q = shop[n]
            return BuyItem(name: n, qty: (q as? NSNumber).map { "\($0.intValue)" } ?? (q as? String) ?? "")
        }
        merchantOn = cfg.bool("merchant_on")
        collectOn = cfg.bool("collect_on")
        collectFrom = Set(cfg.strings("collect_merchants") ?? Prefs.MERCHANTS)
        buyLists = Prefs.buyFrom(cfg)
        edenOn = cfg.bool("eden_on")
        edenPath = cfg.bool("eden_path")
        edenRecord = cfg.bool("eden_record")
        edenPing = cfg.string("eden_ping")
        edenLeave = Set(cfg.strings("eden_leave") ?? [])
        if edenOn && fishOn { fishOn = false }      // old settings could have both; keep Eden
    }

    private static func popFrom(_ cfg: [String: Any]) -> [PopBiome] {
        var saved = cfg.dict("pop_items") ?? [:]
        let order = cfg.dict("pop_order") as? [String: [String]] ?? [:]
        if !saved.isEmpty && saved.values.allSatisfy({ !($0 is [String: Any]) }) {     // one list for every biome
            let old = cfg.strings("pop_biomes") ?? POP_BIOMES
            saved = Dictionary(uniqueKeysWithValues: old.map { ($0, saved as Any) })
        }
        var out = [PopBiome]()
        for (biome, _) in Discord.BIOME_COLOURS {
            guard let items = saved[biome] as? [String: Any] else { continue }
            let names = (order[biome] ?? []).filter { items[$0] != nil }
                + Potions.POP.filter { items[$0] != nil && !(order[biome] ?? []).contains($0) }
            out.append(PopBiome(biome: biome, items: names.map { n in
                let v = items[n]
                let text = (v as? NSNumber).map { "\($0.intValue)" } ?? (v as? String) ?? "1"
                return PopItem(name: n, amount: text)
            }))
        }
        return out
    }

    /// {merchant: items}. An old list shared by every merchant gives each one a copy.
    private static func buyFrom(_ cfg: [String: Any]) -> [String: [BuyItem]] {
        var saved = (cfg.dict("buy_items") ?? [:]).filter { $0.key != "Rin" }      // Rin left the game
        if !Set(saved.keys).isSubset(of: Set(MERCHANTS)) {           // old flat list: {name: {"on", "qty"}}
            let order = cfg.strings("buy_order") ?? []
            let names = order.filter { saved[$0] != nil } + saved.keys.sorted().filter { !order.contains($0) }
            var flat = [String: Any]()
            for n in names {
                guard let item = saved[n] as? [String: Any], (item["on"] as? NSNumber)?.boolValue ?? false else { continue }
                let q = item["qty"]
                flat[n] = (q as? String) ?? (q as? NSNumber).map { "\($0.intValue)" } ?? ""
            }
            saved = Dictionary(uniqueKeysWithValues: MERCHANTS.map { ($0, flat as Any) })
        }
        let orders = cfg.dict("buy_orders") as? [String: [String]] ?? [:]
        var out = [String: [BuyItem]]()
        for m in MERCHANTS {
            let items = saved[m] as? [String: Any] ?? [:]
            let order = (orders[m] ?? []).filter { items[$0] != nil } + items.keys.sorted().filter { !(orders[m] ?? []).contains($0) }
            out[m] = order.map { n in
                let q = items[n]
                return BuyItem(name: n, qty: (q as? String) ?? (q as? NSNumber).map { "\($0.intValue)" } ?? "")
            }
        }
        for (name, amount) in Merchant.wantedFromText(cfg.string("buy_list")) {     // old text box setting
            let key = Merchant.identify(name, Merchant.KNOWN_ITEMS) ?? name
            for m in MERCHANTS where !(out[m] ?? []).contains(where: { $0.name == key }) {
                out[m, default: []].append(BuyItem(name: key, qty: amount.map { String($0) } ?? ""))
            }
        }
        return out
    }

    // MARK: profiles

    /// Saved profile names, A to Z.
    static func profileNames() -> [String] {
        (Settings.load().dict("profiles") ?? [:]).keys.sorted { $0.lowercased() < $1.lowercased() }
    }

    /// How Roblox is shown (Background mode) is not part of a profile.
    private static func mine(_ key: String) -> Bool { !KEEP.contains(key) && !key.hasPrefix("multi_") && !key.hasPrefix("bg_") && !key.hasPrefix("bot_") }

    /// Save every setting except links, ids and PC speed under `name`. nil, or why it couldn't.
    func saveProfile(_ name0: String) -> String? {
        let name = name0.trimmed
        if name.isEmpty || name.count > Prefs.MAX_NAME { return "A profile name is 1 to \(Prefs.MAX_NAME) letters" }
        var all = Settings.load().dict("profiles") ?? [:]
        if all[name] == nil && all.count >= Prefs.MAX_PROFILES { return "\(Prefs.MAX_PROFILES) profiles at most, delete one first" }
        all[name] = snapshot().filter { Prefs.mine($0.key) }
        Settings.save(["profiles": all])
        return nil
    }

    /// Load a saved profile (offs first: Fishing and Eden can't both be on).
    func loadProfile(_ name: String) -> Bool {
        guard let got = (Settings.load().dict("profiles") ?? [:])[name] as? [String: Any] else { return false }
        apply(got)
        return true
    }

    func deleteProfile(_ name: String) {
        var all = Settings.load().dict("profiles") ?? [:]
        all[name] = nil
        Settings.save(["profiles": all])
    }

    /// A built-in preset: Idle, Fishing or Eden.
    func preset(_ name: String) {
        guard let p = Prefs.PRESETS.first(where: { $0.0 == name })?.1 else { return }
        apply(p)
    }

    private func apply(_ got: [String: Any]) { put(got.filter { Prefs.mine($0.key) }) }

    /// Change settings by their config.json keys: what's on screen is saved, then these go over it.
    func put(_ got: [String: Any]) {
        save()
        var merged = got
        // Fishing and Eden (and the two crafters) can't both be on: the one turned on wins
        if (merged["fish_on"] as? Bool) == true && merged["eden_on"] == nil { merged["eden_on"] = false }
        if (merged["eden_on"] as? Bool) == true && merged["fish_on"] == nil { merged["fish_on"] = false }
        if (merged["craft_on"] as? Bool) == true && merged["craft_hp"] == nil { merged["craft_hp"] = false }
        Settings.save(merged)
        load()
        save()
    }

    // MARK: values the run uses

    var sellEvery: Int { max(0, Int(fishSell.trimmed) ?? 0) }
    var runeDelay: Int { max(0, Int(runeAfter.trimmed) ?? 0) }
    var sellAmount: Int { max(1, Int(fishSellAmount.trimmed) ?? 10) }
    /// The wait multiplier the speed slider stands for.
    var pace: Double { Prefs.paceOf(1 / (max(0.1, speed) * Prefs.SPEED_NORMAL)) }
    var craftMinutes: Int { max(5, Int(craftEvery.trimmed) ?? 60) }
    var blessMinutes: Int { min(1440, max(3, Int(blessEvery.trimmed) ?? 30)) }
    var summaryMinutes: Int { min(1440, max(5, Int(summaryMin.trimmed) ?? 60)) }
    var stuckMinutes: Int { min(240, max(3, Int(botStuckMin.trimmed) ?? 10)) }
    var questCapMinutes: Int { min(1440, max(5, Int(questCapMin.trimmed) ?? 30)) }

    /// The Flarg auto-buy list as saved: {item: amount, or "" for all}.
    var fishShopSaved: [String: Any] {
        var d = [String: Any]()
        for i in fishShop {
            let q = i.qty.trimmed
            d[i.name] = q.isDecimalNumber && (Int(q) ?? 0) > 0 ? min(Int(q)!, Fishing.MOST_WANTED) as Any : ""
        }
        return d
    }

    /// [biome: [(potion, amount)]] for biomes with potions, in list order; blank or bad amounts count as 1, 0 is skipped.
    var popItems: [String: [(String, Int)]] {
        var out = [String: [(String, Int)]]()
        for b in popSets {
            let got = b.items.map { i -> (String, Int) in
                let t = i.amount.trimmed
                return (i.name, t.isDecimalNumber ? Int(t) ?? 1 : 1)
            }
            if !got.isEmpty { out[b.biome] = got }
        }
        return out
    }

    /// {merchant: {name: amount}}, nil = as many as the shop has.
    var wantedItems: [String: [String: Int?]] {
        var out = [String: [String: Int?]]()
        for (m, items) in buyLists {
            var list = [String: Int?]()
            for i in items {
                let q = i.qty.trimmed
                list[i.name] = q.isDecimalNumber && (Int(q) ?? 0) > 0 ? Int(q) : nil
            }
            out[m] = list
        }
        return out
    }

    /// Every setting as config.json keys (what save() writes).
    func snapshot() -> [String: Any] {
        var pop = [String: Any](), popOrder = [String: Any]()
        for (biome, items) in popItems {
            var d = [String: Any]()
            for (n, a) in items { d[n] = a }
            pop[biome] = d
            popOrder[biome] = items.map { $0.0 }
        }
        var buy = [String: Any](), orders = [String: Any]()
        for (m, items) in buyLists {
            var d = [String: Any]()
            for i in items { d[i.name] = i.qty.trimmed }
            buy[m] = d
            orders[m] = items.map { $0.name }
        }
        return [
            "background_on": backgroundOn, "biome_pings": biomePings, "merchant_pings": merchantPings,
            "summary_on": summaryOn, "summary_min": summaryMinutes, "summary_hook": summaryHook, "summary_bot": summaryBot,
            "bot_on": botOn, "bot_token": botToken.trimmed, "bot_owner": botOwner.trimmed, "bot_alerts": botAlerts,
            "bot_stuck": botStuck, "bot_stuck_min": stuckMinutes,
            "fischl_on": fischlOn, "fischl_skip": Fischl.ITEMS.filter { fischlSkip.contains($0) },
            "fischl_points": Fischl.ITEMS.filter { fischlPoints.contains($0) }, "fischl_skip_set": true,
            "dailyq_on": dailyqOn, "bless_on": blessOn, "bless_every": blessMinutes, "bless_biomes": blessBiomes.sorted(),
            "vip_plus": vipPlus, "walk_abyssal": walkAbyssal,
            "auto_items": autoItems, "hold_biomes": Array(holdBiomes).sorted(), "selector_on": selectorOn,
            "selector_biome": selectorPick, "pop_on": popOn, "pop_items": pop, "pop_order": popOrder, "anti_afk": antiAfk,
            "merchant_on": merchantOn, "webhook_url": Discord.cleanURL(webhook), "private_server": Game.tidyLink(server),
            "auto_reconnect": autoReconnect, "rejoin_browser": rejoinBrowser, "bg_on": bgOn, "pc_speed": pace, "pc_speed_v": 2,
            "low_end": pace >= 1.5, "eden_on": edenOn, "craft_hp": craftHp, "craft_on": craftOn,
            "craft_names": craftNames.joined(separator: ", "), "craft_every": craftMinutes, "craft_readd": craftReadd,
            "memory_on": memoryOn, "memory_skip": memorySkip.sorted(), "quest_on": questOn, "quest_kinds": questKinds.sorted(),
            "quest_dismiss": questDismiss, "hunt_aura": huntAura.trimmed, "chalice_on": chaliceOn,
            "chalice_biomes": Chalice.ORDER.filter { chaliceBiomes.contains($0) },
            "eden_path": edenPath, "eden_record": edenRecord, "eden_ping": edenPing.trimmed, "fish_on": fishOn,
            "fish_vip": fishVip, "fish_sell": sellEvery, "fish_sell_all": fishSellAll, "fish_full_check": fishFullCheck,
            "fish_sell_amount": sellAmount, "fish_shop_on": fishShopOn, "fish_shop": fishShopSaved,
            "craft_buy_lucky": craftBuyLucky, "quest_skip": String(questSkip.trimmed.prefix(300)),
            "quest_break_biomes": QuestBoard.BREAK_BIOMES.filter { questBreakBiomes.contains($0) },
            "quest_res_biomes": QuestBoard.RES_BIOMES.filter { questResBiomes.contains($0) },
            "quest_cap_on": questCapOn, "quest_cap_min": questCapMinutes, "eden_leave": edenLeave.sorted(),
            "collect_on": collectOn,
            "collect_merchants": Prefs.MERCHANTS.filter { collectFrom.contains($0) },
            "clip_on": clipOn, "clip_min": clipFrom.trimmed, "clip_quality": clipQuality, "clip_key_on": clipKeyOn,
            "clip_keys": clipKeys, "equip_on": equipOn, "equip_aura": equipName.trimmed, "buy_items": buy,
            "buy_orders": orders, "buy_list": "",
        ]
    }

    func save() {
        if loading { return }
        Settings.save(snapshot())
    }
}
