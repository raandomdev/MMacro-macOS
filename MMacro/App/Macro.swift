import AppKit
import Carbon.HIToolbox
import Combine
import IOKit.pwr_mgt

/// A value guarded by a lock: the run, the log watcher and the cache watcher all touch these.
@propertyWrapper
final class Locked<T> {
    private var value: T
    private let lock = NSLock()
    init(wrappedValue: T) { value = wrappedValue }
    var wrappedValue: T {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

/// One watcher's stop flag (Python made a fresh threading.Event per start).
final class StopFlag {
    @Locked var set = false
}

/// Tracks biome changes; each biome pings once per cooldown, even at start.
final class BiomeWatcher {
    let cooldown: Double
    var current: String?
    private var lastAlert = [String: Double]()

    init(cooldown: Double = 300) { self.cooldown = cooldown }

    /// (biome, alert) on a change, else nil.
    func feed(_ name0: String?, now: Double? = nil) -> (String, Bool)? {
        guard let n = name0, !n.isEmpty else { return nil }
        let name = n.uppercased()
        if name == current { return nil }
        let t = now ?? wall()
        current = name
        let last = lastAlert[name]
        let alert = last == nil || t - last! >= cooldown
        if alert { lastAlert[name] = t }
        return (name, alert)
    }
}

/// The macro itself: Start, Stop, the run loop and everything it does between (app.py's App).
final class Macro: ObservableObject {
    static let TITLE = "MMacro"
    static let VERSION = "1.6.0"
    static let RELEASES = "https://api.github.com/repos/ManasAarohi1/MMacro/releases/latest"
    static let RELEASE_PAGE = "https://github.com/ManasAarohi1/MMacro/releases/latest"

    static let ITEM_EVERY_S: [String: Double] = [Game.SC: 20 * 60, Game.BR: 35 * 60]
    static let ITEM_RETRY_S = 5.0 * 60
    static let ITEM_SPARE_S = 15.0
    static let RUNE = "cursed rune fragment"
    static let RUNE_TRIES = 2, RUNE_RETRY_S = 60.0
    static let SELECTOR_RETRY_S = 5.0 * 60
    static let HOLD_BIOMES: Set<String> = Set(Prefs.HOLD_DEFAULT)
    static let QUEST_EVERY_S = 60.0 * 60     // a new quest an hour, while a slot is free
    static let QUEST_RETRY_S = 15.0 * 60
    static let QUEST_LOOK_S = 30.0           // how often the Quests dot is checked
    static let QUEST_SOON_S = 120.0          // back to the board after a delivery or a hunt
    static let HUNT_REST_S = 3600.0          // wait after a Player Hunt gives up
    static let CHALICE_TRIPS = 2             // Grail trips with no offer per biome before it is skipped
    static let CHALICE_RETRY_S = 60.0
    static let AFK_QUIET_S = 1.5             // jump in a typing pause this long,
    static let AFK_WAIT_S = 120.0            // or after this long anyway
    static let SELECTOR_REFUSED_S = 11.0 * 60
    static let SELECTOR_REFUSALS = 3
    static let SELECTOR_MISSES = 3
    static let REJOIN_WAITS = [15.0, 30.0, 60.0]
    static let IN_GAME_S = 150.0
    static let OUT_S = 180.0
    static let PLAY_EVERY_S = 20.0
    static let STALL_S = 600.0
    static let SLEPT_S = 60.0
    static let WATCH_EVERY = 0.5
    static let CRASH_WAITS = [30.0, 60.0, 120.0, 300.0]
    static let LOOK_EVERY_S = 1.5
    static let AFK_EVERY_S = 300.0
    static let EDEN_RETRY_S = 60.0
    static let EDEN_GIVE_UP_S = 30.0 * 60
    static let EDEN_AFK_REST_S = 900.0
    static let CRACK = "portable crack"
    static let CRACK_S = 3.0
    static let EQUIP_RETRY_S = 5.0 * 60
    static let JOIN_NONE_S = 300.0
    static let EQUIP_GAP_S = 90.0
    static let MERCHANT_STALE_S = 150.0
    static let LATE_RESULT_S = 8.0
    static let DAILY_UTC_S = 60.0            // daily reset is midnight UK time; press a minute after
    static let DAILY_LATE_S = 90.0
    static let STRAY_EVERY_S = 20.0
    static let MERCHANT_REPEAT_S = 600.0
    static let MERCHANT_TRIES = 3
    static let REOPEN_WHY = "a merchant was loaded past the block"
    static let BLOCK_HOLD_S = 60.0           // a block rewritten this soon was undone by Roblox: don't reopen for it
    static let DAILY_AGAIN_S = [5.0 * 60, 10.0 * 60, 60.0 * 60]       // looks again after the reset, in case it lagged
    static let CLOCK_URLS = ["https://www.google.com", "https://www.cloudflare.com", "https://github.com"]
    static let STATS_FIRST_S = 30.0
    static let STATS_EVERY_S = 600.0
    static let CRAFT_LUCKIES = 250           // Lucky Potions a Heavenly Potion takes, bought with fish points
    static let CRAFT_RETRY_S = 10.0 * 60
    static let CRAFT_SELL_SOON_S = 3.0 * 60
    static let CRAFT_POSTED_S = 15.0         // a crafted notification this soon after a post is the same one
    static let MEMORY_EVERY_S = 12.0 * 60 * 60 + 60
    static let MEMORY_RETRY_S = 15.0 * 60
    static let BR_CHECK_S = 20.0             // a BR used this long ago should have started a biome
    static let BR_AGAIN_S = 60.0             // none did (a little early): one more go after this
    static let CRAFT_POINTS_S = 5.0 * 60     // short of fish points for Lucky Potions: look again this soon
    static let WALKS: Set<String> = ["quest", "memory", "chalice", "craft", "fischl"]
    static let ABYSSAL = "Abyssal Hunter"    // worn for walks when Abyssal Hunter Walks is on
    static let FISCHL_EVERY_S = 24.0 * 60 * 60       // once a day: the shop's timer says when, this if it can't be read
    static let DAILYQ_EVERY_S = 2.0 * 60 * 60        // Daily Quests looked at this often, sooner when its dot shows
    static let DAILYQ_RETRY_S = 15.0 * 60
    static let DAILYQ_WAIT_S = 5.0 * 60      // potions to pick up: looked at again after this
    static let DAILYQ_SOON_S = 90.0          // back to claim after doing one
    static let DAILYQ_TRIES = 3              // goes at one quest a day
    static let DAILYQ_WAITS = 12             // quick looks a day at potions being picked up, then only the normal ones
    static let DAILYQ_OBBY_S = 150.0         // the blessing takes about 2 minutes to come back
    static let DAILYQ_OBBY_RUNS = 12         // obby runs a day (one a visit)
    static let DAILYQ_NEW_S = 5.0 * 60       // new quests for everyone at midnight UTC: the rejoin waits 5 min past it
    static let DAILYQ_REJOIN = "new daily quests"
    static let OBBY_TRIES = 3                // walks a run, until the blessing is taken
    static let OBBY_REST_S = 80.0            // after a run, so the next one gets to the top once the blessing is back
    static let BLESS_RETRY_S = 5.0 * 60      // an obby run that didn't happen is tried again after this
    static let STUCK_REJOIN_S = 60.0 * 60    // without fishing, a Collection that never opens restarts Roblox this often at most
    static let CHALICE_SHORT: Set<String> = ["WINDY", "SNOWY", "RAINY"]     // 2-minute biomes: a late trip never makes it
    static let CHALICE_LATE_S = 40.0
    static let SELECTOR_ITEMS_S = 20.0 * 60 + 30     // SC and BR do nothing for this long after the Biome Selector
    static let NO_WINDOW_TRIES = 5           // rejoins in a row with no Roblox window: stop, retrying won't help
    static let CLOSED_WAIT_S = 10.0          // Roblox closed with the game: maybe by hand, time to press Stop first
    static let STALE_LOG_S = 600.0           // a drop logged this long ago is not the Roblox open now
    static let AFK_RETRY_S = 60.0
    static let STRAY_QUIET_S = 60.0          // no stray closing while you use the mouse or keys
    static let STILL_PUBLIC = "still in a public server"
    /// Idle (all of these off, no clip key): nothing but Anti-AFK touches Roblox.
    static let IDLE_OFF: [KeyPath<Prefs, Bool>] = [\.fishOn, \.edenOn, \.questOn, \.craftOn, \.craftHp, \.memoryOn,
                                                 \.fischlOn, \.dailyqOn, \.blessOn, \.chaliceOn, \.selectorOn, \.popOn, \.equipOn, \.autoItems,
                                                 \.merchantOn, \.collectOn, \.autoReconnect]
    static let F2_GRACE_S = 0.5              // F2 this soon after Start is the same key press, not a stop

    static let CACHE_UNREADABLE = "MMacro can't see merchants: it can't read a Roblox file. Quit Roblox, delete the "
        + "rbx-storage.db files in ~/Library/Roblox (Roblox makes them again), then open Roblox normally."
    static let NO_CACHE = "Merchant Detection needs a Roblox file (rbx-storage.db) not found on this Mac.\n\n"
        + "Open Roblox once and try again, or turn Merchant Detection off."
    static let LOG_IDLE_TOAST = "MMacro can't see biomes or merchants: Roblox stopped writing its log file. Restart Roblox. "
        + "If it keeps happening, make a bug report"
    static let MERCHANT_REOPEN_TOAST = "MMacro closed Roblox to spot merchants. Rejoins in about 30 seconds. Keep MMacro running"

    let prefs = Prefs()

    // UI state
    @Published var running = false
    @Published var stopping = false
    @Published var phase = "idle"
    @Published var phaseColour = Theme.dim
    @Published var biomeText = ""
    @Published var equipHint = ""
    @Published var updateNote = ""
    @Published var permissionsOK = true

    // run state, shared between threads
    @Locked var url = ""
    @Locked var useItems = false
    @Locked var serverLink = ""
    @Locked var reconnectOn = false
    @Locked var browserRejoin = false
    @Locked var pace = Prefs.PACES["normal"]!
    @Locked var needRejoin: String? = nil
    @Locked var startAgain = false
    @Locked var itemDue = [String: Double]()
    @Locked var keyStop = false
    @Locked var played = false
    @Locked var runeBiomes = Set<String>()
    @Locked var runeWait = 0.0
    @Locked var runeDue: Double? = nil
    @Locked var runeTries = 0
    @Locked var selectorBiome: String? = nil
    @Locked var selectorDue: Double? = nil
    @Locked var selectorRefused = 0
    @Locked var selectorMissed = 0
    @Locked var popBiomes = Set<String>()
    @Locked var popDue: String? = nil
    @Locked var popList = [String: [(String, Int)]]()
    @Locked var popLeft: (String, [(String, Int)])? = nil
    @Locked var rejoining = false
    @Locked var watch: Watch? = nil
    @Locked var merchantDetect = false
    @Locked var blockOn = false
    @Locked var blocked = [String: Int64?]()
    @Locked var blockPath: String? = nil
    let blockLock = NSLock()
    @Locked var gotPastBlock = false
    @Locked var merchantDue: String? = nil
    @Locked var merchantAt = 0.0
    @Locked var merchantTries = 0
    @Locked var merchantPosted = [String: Double]()
    @Locked var collect = false
    @Locked var wanted = [String: [String: Int?]]()          // one buy list per merchant
    @Locked var collectNames = Set<String>()
    @Locked var clipper: Clipper? = nil
    @Locked var clipMin = 0
    @Locked var equipAura: String? = nil
    @Locked var crackOn = false
    @Locked var inDimension = true
    @Locked var equipDue: Double? = nil
    @Locked var equipBusyAt = 0.0
    @Locked var auraLogged: (String?, Double) = (nil, 0)
    @Locked var runWall = 0.0
    @Locked var equipFails = 0
    @Locked var joinedAt = 0.0
    @Locked var spawnAt = 0.0                // last real server join (not Start): on the spawn pad then
    @Locked var movedAt = 0.0                // last walk of any kind (or Start): spawnAt > movedAt = still on the pad
    @Locked var idleOnly = false             // Idle: Anti-AFK only, nothing else clicks in Roblox
    @Locked var brUsed: (Double, Double)? = nil      // last BR visit (start, end), checked for a biome after
    @Locked var brRetry = false
    @Locked var itemsHeld = false            // a held back use was posted
    @Locked var itemMiss = [String: Int]()   // passes in a row an item wasn't found
    @Locked var edenLeave = Set<String>()    // biomes Eden waits out in the main world
    @Locked var edenBack = ""                // why the crack is owed: used once the walks due are done
    @Locked var crackAt = 0.0
    @Locked var crackFails = 0
    @Locked var abyssalAt = -1e9             // the Abyssal swap for a walk isn't clipped as a roll
    @Locked var abyssalOn = false
    @Locked var abyssalRetry = 0.0
    @Locked var walkAbyssal = false
    @Locked var fishVip = true
    @Locked var worn = Set<String>()         // auras worn this session: one worn again was put back on, not rolled
    @Locked var huntEnd = -1e9
    @Locked var stuckAt = -1e9
    @Locked var obbyAt = -1e9
    @Locked var fischlDue: Double? = nil
    @Locked var dailyqDue = 0.0
    @Locked var dailyqLook = 0.0
    @Locked var dailyqDot = 0.0
    @Locked var dailyqSeen = 0
    @Locked var dailyqDay: Int? = nil
    @Locked var dailyqTries = [String: Int]()
    @Locked var blessDue = 0.0
    @Locked var fromDiscord = false          // no box on the Mac for a Start pressed in Discord
    @Locked var gaveUp = ""                  // why Start was refused or the run gave up, for the Discord bot
    @Locked var closeAfter = false           // Roblox closes too once the run has ended
    @Locked var reopening = false
    weak var logTold: Watch?                 // the Watch a stale Roblox log was shown for
    @Locked var craftBuy = true              // Auto Heavenly Potion buys its Lucky Potions
    @Locked var questFresh = true            // quest state is kept between Starts, set once
    @Locked var boardAt = 0.0
    @Locked var biomeNow = ""
    @Locked var biomeAt = 0.0                // wall clock the biome started
    // Quest Board and the Grail
    @Locked var questOn = false
    @Locked var questDue: Double? = nil
    @Locked var questWasOn = false
    @Locked var questLook = 0.0
    @Locked var questTried = [String: Int]()   // delivery title -> failed tries (0 = may have worked)
    @Locked var questLookBoard = false       // next visit checks the board even with every slot taken
    @Locked var grailWait: String? = nil     // biome a Resonance quest is waiting for
    @Locked var hunting = false              // Player Hunt wears its own aura
    @Locked var huntRest = 0.0
    @Locked var chaliceOn = false
    @Locked var chalicePicked = Set<String>()
    @Locked var chaliceTries = [String: Int]()
    @Locked var chaliceAt = 0.0
    let chalice: Chalice.Boost = {
        let cfg = Settings.load()
        return Chalice.Boost(active: cfg["chalice_active"], until: cfg["chalice_until"])
    }()
    @Locked var fisher: Fisher? = nil
    @Locked var outSince: Double? = nil
    @Locked var lookAt = 0.0
    @Locked var playedAt = 0.0
    @Locked var beat = mono()
    @Locked var restartRun = false
    @Locked var runID = 0
    @Locked var dailyAt = 0.0
    @Locked var dailyBy = 0.0
    @Locked var biomeStop: StopFlag? = nil
    @Locked var closing = false
    @Locked var capturingKeys = false
    @Locked var ran = false
    @Locked var holdBiomes: Set<String> = Macro.HOLD_BIOMES     // "Doesn't use in": no SC, BR or Selector in these
    @Locked var startedAt = -1e9
    @Locked var stopWhy = ""                 // goes in the "Macro stopped" post
    @Locked var blockAt = [String: Double]()
    @Locked var blockUndone = false
    @Locked var selectorStray = 0
    // crafting at Stella's cauldron
    @Locked var craftList = [String]()       // Auto craft's items, taken in turn
    @Locked var craftDue: Double? = nil
    @Locked var craftAgain: String? = nil    // go back now to add everything for this one
    @Locked var craftTurn = 0
    @Locked var craftStage: String? = nil    // Auto Heavenly Potion: "cauldron", "buy", "wait" or nil
    @Locked var craftAt = 0.0
    @Locked var craftShort = 0
    @Locked var craftReadd = false
    @Locked var craftEveryMin = 60
    @Locked var atCauldron = false
    @Locked var craftPosted = -1e9
    // Memory Match
    @Locked var memoryDue: Double? = nil
    @Locked var memoryFails = 0
    @Locked var memoryOn = false
    // stats
    @Locked var stats: Stats.Run? = nil
    @Published var statsTick = 0             // bumped when the counts change, for the Stats window
    // the PC clock can be off: Discord's daily reset and timestamps use internet time
    @Locked static var clockOff = 0.0

    let cache = MerchantCache.Tracker()
    private var lastHotkey = [String: Double]()
    private var bag = Set<AnyCancellable>()
    private var awake: IOPMAssertionID = 0

    init() {
        blockOn = prefs.merchantOn
        prefs.$merchantOn.sink { [weak self] on in
            self?.blockOn = on
            if !on { self?.merchantDetect = false }           // a run going stops looking for merchants too
        }.store(in: &bag)
        prefs.$autoReconnect.sink { [weak self] on in         // turned on or off mid-run counts at once
            guard let self = self else { return }
            self.reconnectOn = on && Game.deeplink(self.serverLink) != nil
        }.store(in: &bag)
        prefs.$walkAbyssal.sink { [weak self] on in self?.walkAbyssal = on }.store(in: &bag)
        prefs.$fishVip.sink { [weak self] on in self?.fishVip = on }.store(in: &bag)
        prefs.objectWillChange.debounce(for: .milliseconds(800), scheduler: RunLoop.main).sink { [weak self] _ in
            guard let self = self else { return }
            self.wanted = self.prefs.wantedItems               // list edits apply mid-run too
            self.popList = self.prefs.popItems
        }.store(in: &bag)
        setPhase("idle", Theme.dim)
        Stats.BIOMES = Discord.BIOME_COLOURS.map { $0.0.pretty }
        Stats.KNOWN = Set(Discord.BIOME_COLOURS.filter { !Discord.HALLOWEEN.contains($0.0) }.map { $0.0.pretty })
        runInBackground("mmacro.cache") { [weak self] in self?.watchCache() }
        runInBackground("mmacro.hotkeys") { [weak self] in self?.pollHotkeys() }
        runInBackground("mmacro.auras") { [weak self] in
            do {
                Log.note("clip", "aura list from GitHub: \(try Auras.refresh()) auras")
            } catch {
                Log.note("clip", "aura list not fetched, using the saved one: \(error)")
            }
            DispatchQueue.main.async { [weak self] in self?.correctAura(quiet: true) }
        }
        runInBackground("mmacro.clock") { Macro.checkClock() }
        checkUpdate()
        DiscordBot.shared.attach(self)
        refreshPermissions()
    }

    // MARK: plumbing

    var windowTitle: String { phase == "idle" ? Macro.TITLE : "\(Macro.TITLE)  |  \(phase)" }

    func refreshPermissions() {
        permissionsOK = Input.trusted && ScreenCapture.allowed
    }

    /// Status in the window and its title bar.
    func setPhase(_ text0: String, _ colour: NSColor = Theme.text) {
        let text = text0.replacingOccurrences(of: " -- ", with: ", ").replacingOccurrences(of: " - ", with: ", ")
        let apply = { [weak self] in
            guard let self = self else { return }
            self.phase = text.isEmpty ? "idle" : text
            self.phaseColour = colour
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func notice(_ text: String, _ colour: NSColor = Theme.text, ms: Int = 2200) {
        DispatchQueue.main.async { Toast.shared.show(text, colour: colour, ms: ms) }
    }

    /// Discord and the status at once.
    func tell(_ title: String, _ detail: String = "", _ colour: Int? = nil, _ area: String = "Macro", shot: Data? = nil) {
        Discord.event(url, title, detail, colour ?? Discord.INFO, area: area, shot: shot)
        setPhase(title + (detail.isEmpty ? "" : " - " + detail))
    }

    /// Reads a setting from the window (the run thread's view of the Tk variables).
    func ui<T>(_ read: @escaping (Prefs) -> T) -> T { onMain { read(prefs) } }

    static func clipFloor(_ text: String) -> Int {
        let s = Re.sub("[,\\s_]", "", text)
        if let d = Double(s), d.isFinite { return max(1, Int(min(d, 9e18))) }
        return 1_000_000_000                 // junk means 1 in a billion, never every roll
    }

    /// Now by internet time (the PC clock plus how far off it was found).
    static func utcNow() -> Double { wall() + clockOff }

    /// How far off the PC clock is, from a web server's Date header. Throws if none answered.
    @discardableResult
    static func syncClock(timeout: Double = 10) throws -> Double {
        var why: Error?
        for u in CLOCK_URLS {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.httpMethod = "HEAD"
            req.setValue("MMacro", forHTTPHeaderField: "User-Agent")
            let t0 = wall()
            var date: String?
            var failed: Error?
            let done = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: req) { _, resp, err in
                date = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date")
                failed = err
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + timeout + 1)
            let t1 = wall()
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let d = date, let at = f.date(from: d) {
                clockOff = at.timeIntervalSince1970 + 0.5 - (t0 + t1) / 2     // the header drops the fraction
                return clockOff
            }
            why = failed
        }
        throw MacroError.runtime("no time server answered: \(why.map { "\($0)" } ?? "no Date header")")
    }

    /// Seconds UK time is ahead of GMT at t: an hour from the last Sunday of March to the last of October (01:00 GMT).
    static func ukAhead(_ t: Double) -> Double {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let y = cal.component(.year, from: Date(timeIntervalSince1970: t))
        func lastSunday(_ m: Int) -> Double {
            let d = cal.date(from: DateComponents(year: y, month: m, day: 31, hour: 1))!
            let back = (cal.component(.weekday, from: d) + 6) % 7          // weekday 1 = Sunday
            return d.timeIntervalSince1970 - Double(back) * 86400
        }
        return lastSunday(3) <= t && t < lastSunday(10) ? 3600 : 0
    }

    /// Next press, by internet time: just after midnight UK time, then a few more looks after that.
    static func nextDaily(_ now0: Double? = nil) -> Double {
        let now = now0 ?? utcNow()
        let day = (now / 86400).rounded(.down) * 86400
        var times = [Double]()
        for d in [day - 86400, day, day + 86400, day + 2 * 86400] {
            let base = d - ukAhead(d) + DAILY_UTC_S
            times += [base] + DAILY_AGAIN_S.map { base + $0 }
        }
        return times.filter { $0 > now }.min()!
    }

    /// A rejoin now would lose this biome.
    static func stays(_ name: String) -> Bool { Discord.isRare(name) || Discord.CONCERTS[Discord.baseBiome(name)] != nil }

    /// The picked biome `name` is, or nil.
    static func runeBiome(_ name: String, _ picked: Set<String>) -> String? {
        let squashed = Discord.baseBiome(name).replacingOccurrences(of: " ", with: "")
        return picked.sorted().first { $0.replacingOccurrences(of: " ", with: "") == squashed }
    }

    func deviceLine() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #if arch(arm64)
        let arch = "Apple silicon"
        #else
        let arch = "Intel"
        #endif
        var client = "no Roblox window"
        if let w = Roblox.findWindow() {
            let c = Roblox.clientRect(w)
            client = "\(c.w)x\(c.h) at \(c.x),\(c.y)\(Roblox.fullscreen(w) ? " (fullscreen)" : "")"
        }
        let screens = onMain { NSScreen.screens.map { s in "\(Int(s.frame.width))x\(Int(s.frame.height)) @\(Int(s.backingScaleFactor))x" } }
        return "v\(Macro.VERSION), macOS \(os), \(arch), screens \(screens.joined(separator: ", ")), Roblox client \(client), "
            + "Accessibility \(Input.trusted ? "on" : "OFF"), Screen Recording \(ScreenCapture.allowed ? "on" : "OFF")"
    }

    func appendHistory(_ biome: String) {
        Paths.ensureAppDir()
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = jsonString(["ts": wall(), "time": f.string(from: Date()), "biome": biome]) + "\n"
        let path = Paths.historyFile
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        }
    }

    // MARK: hotkeys (fn+F1 / fn+F2 on most Mac keyboards)

    private func pollHotkeys() {
        var was = [Int: Bool]()
        while !closing {
            autoreleasepool {
                for (code, which) in [(kVK_F1, "start"), (kVK_F2, "stop")] {
                    let held = Input.isDown(CGKeyCode(code))
                    if held && !(was[code] ?? false) && !capturingKeys { onKey(which) }
                    was[code] = held
                }
            }
            rest(0.03)                                      // a key press lasts far longer; 100 Hz was wasted CPU
        }
    }

    private func onKey(_ which: String) {
        let now = mono()
        if now - (lastHotkey[which] ?? -1e9) < 0.75 { return }      // a held key repeats
        lastHotkey[which] = now
        Log.note("run", "hotkey key=F\(which == "start" ? 1 : 2)")
        if which == "stop" {
            let since = now - startedAt
            if Input.isDown(CGKeyCode(kVK_F1)) || since < Macro.F2_GRACE_S {
                // a key that sends F1 and F2 together
                Log.note("run", String(format: "WARN hotkey_f2_ignored f1_held_or_just_started=true since_start_s=%.2f", since))
                return
            }
            stopWhy = "F2 pressed"
            Game.ABORT = true                                       // the run sees this right away
        }
        DispatchQueue.main.async { [weak self] in self?.keyAction(which) }
    }

    private func keyAction(_ which: String) {
        if which == "start" {
            if running && Game.ABORT {
                notice("MMacro: stopping, then starting again", Theme.dim)
                startAgain = true
                setPhase("stopping, then starting again", Theme.dim)
            } else if running {
                notice("MMacro is already running  (F2 stops it)", Theme.accent)
            } else {
                notice("MMacro: starting", Theme.good, ms: 1200)
                setPhase("starting", Theme.good)
                start()
            }
        } else {
            keyStop = running
            notice(running ? "MMacro: stopping" : "MMacro is not running  (F1 starts it)", running ? Theme.bad : Theme.dim)
            if running { stop() }
        }
    }

    // MARK: updates

    func checkUpdate() {
        runInBackground("mmacro.update") { [weak self] in
            for attempt in 0..<4 {
                guard let url = URL(string: Macro.RELEASES) else { return }
                var req = URLRequest(url: url, timeoutInterval: 10)
                req.setValue(Macro.TITLE, forHTTPHeaderField: "User-Agent")
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let done = DispatchSemaphore(value: 0)
                var tag: String?
                var failure: String?
                URLSession.shared.dataTask(with: req) { data, _, error in
                    if let e = error { failure = e.localizedDescription }
                    if let d = data, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        tag = obj["tag_name"] as? String
                    }
                    done.signal()
                }.resume()
                _ = done.wait(timeout: .now() + 15)
                if let f = failure {
                    Log.note("update", "check failed (try \(attempt + 1) of 4): \(f)")
                    rest(20)
                    continue
                }
                if let t = tag, Macro.version(Macro.VERSION).lexicographicallyPrecedes(Macro.version(t)) {
                    Log.note("update", "\(t) is out upstream (this port is \(Macro.VERSION))")
                    DispatchQueue.main.async { self?.updateNote = "MMacro \(t.trimmingCharacters(in: CharacterSet(charactersIn: "v"))) is out upstream" }
                } else {
                    Log.note("update", "up to date (\(Macro.VERSION))")
                }
                return
            }
        }
    }

    static func version(_ text: String) -> [Int] { Re.findall("\\d+", text).prefix(3).compactMap { Int($0) } }

    // MARK: biome alerts

    func startBiomes(_ url: String) {
        if let s = biomeStop, !s.set { return }
        if !(url.hasPrefix("https://") || merchantDetect || clipper != nil || equipAura != nil || !runeBiomes.isEmpty
             || selectorBiome != nil || !popBiomes.isEmpty || useItems      // needs the biome
             || prefs.questOn || prefs.chaliceOn || prefs.blessOn           // Resonance, Chalice, blessing
             || prefs.botOn) { return }                                     // the Discord bot's alerts
        let flag = StopFlag()
        biomeStop = flag
        runInBackground("mmacro.biomes") { [weak self] in self?.watchBiomes(url, flag) }
    }

    private func watchBiomes(_ url: String, _ flag: StopFlag) {
        let cfg = Settings.load()
        Discord.event(url, "MMacro started", "", Discord.GOOD)
        setPhase("watching biomes", Theme.good)
        let watcher = BiomeWatcher(cooldown: cfg.double("cooldown_seconds", 300))
        merchantPosted = [:]
        var lastAura: String?                         // the first one seen was already on
        RobloxLog.follow(stop: { flag.set || self.closing }) { line in
            lastAura = self.readLine(line, url, watcher, lastAura)
        }
        Discord.event(url, "MMacro stopped", stopWhy)
        if biomeStop === flag { biomeStop = nil }
        setPhase(running ? "running" : "idle", Theme.dim)
    }

    /// Posts a merchant once per visit and queues collection if wanted.
    func merchantArrived(_ merchant: String, _ how: String, url: String? = nil) {
        if QuestBoard.inPublic { return }                   // a public server: not ours to post or visit
        if wall() - (merchantPosted[merchant] ?? 0) <= Macro.MERCHANT_REPEAT_S { return }
        merchantPosted[merchant] = wall()
        Log.note("merchant", "merchant_arrived name=\"\(merchant)\" via=\"\(how)\"")
        Discord.merchant(url ?? self.url, merchant,
                         server: serverLink.isEmpty ? Settings.load().string("private_server") : serverLink)
        setPhase("\(merchant) arrived", Theme.good)
        if collect && collectNames.contains(merchant) {
            merchantDue = merchant
            merchantAt = mono()
            merchantTries = 0
        }
    }

    /// Watches Roblox's cache for merchant animations and keeps the block up.
    private func watchCache() {
        var said = false, posted = false
        while !closing {
            autoreleasepool {
                do {
                    let came = try cache.poll()
                    said = false
                    posted = false
                    if !came.isEmpty && running && merchantDetect {
                        for name in came { merchantArrived(name, "cache") }
                    }
                    try keepBlock()
                } catch {
                    if !said {
                        let path = cache.cache() ?? ""
                        let bad = path.isEmpty ? [] : MerchantCache.unreadable(path)
                        Log.note("merchant", "Roblox's cache could not be read: \(error) (\(path.replacingOccurrences(of: Paths.home, with: "~"))"
                                 + (bad.isEmpty ? "" : "; cannot open " + bad.joined(separator: ", ")) + ")")
                        said = true
                    }
                    if !posted && running && merchantDetect {
                        Discord.event(url, "Merchant Detection is not working", Macro.CACHE_UNREADABLE, Discord.BAD, area: "Merchant")
                        posted = true
                    }
                }
            }
            rest(2)
        }
    }

    /// Block merchant animations while detection is on, take the block out when off.
    private func keepBlock() throws {
        let keys = MerchantCache.allFileKeys
        blockLock.lock()
        defer { blockLock.unlock() }
        if closing || keys.isEmpty { return }
        if blockOn {
            guard let path = cache.cache() else { return }
            let wrote = try MerchantCache.block(keys, path)
            if !wrote.isEmpty {
                cache.forget(Array(wrote.keys))
                let now = mono()
                let undone = wrote.keys.contains { now - (blockAt[$0] ?? -1e9) < Macro.BLOCK_HOLD_S }
                blockAt = blockAt.merging(wrote.keys.map { ($0, now) }) { $1 }
                if undone {                                 // Roblox put it back, not a merchant load: no reopen
                    if !blockUndone { Log.note("merchant", "WARN block_undone action=reblock reopen=false") }
                    blockUndone = true
                } else {
                    blockUndone = false
                    let past = loadedAlready(wrote)
                    Log.note("merchant", "block_written n=\(wrote.count) again=\(!blocked.isEmpty) already_loaded=\(past)")
                    gotPastBlock = gotPastBlock || past
                }
                blocked = blocked.merging(wrote) { $1 }
                blockPath = path
            }
        } else if !blocked.isEmpty || !cache.ours.isEmpty {
            try unblock(keys.union(MerchantCache.OLD_FILES))      // older versions' boss blocks go back too
        }
    }

    private func unblock(_ keys: Set<String>) throws {
        let path = blockPath ?? cache.cache()
        Log.note("merchant", "block_removed n=\(try MerchantCache.unblock(keys, path))")
        blocked = [:]
        blockPath = nil
    }

    /// True if Roblox loaded a real animation before the block (it won't reread it until reopened).
    func loadedAlready(_ list: [String: Int64?]? = nil) -> Bool {
        let b = list ?? blocked
        let starts = Roblox.players().map { $0.started }.filter { $0 > 0 }
        guard let first = starts.min() else { return false }
        return b.values.contains { t in (t ?? 0) > 0 && Double(t!) / 1000.0 > first }
    }

    /// Handles one log line. Returns the aura worn after it.
    private func readLine(_ line: String?, _ url: String, _ watcher: BiomeWatcher, _ last0: String?) -> String? {
        var lastAura = last0
        let biome = line.flatMap { RobloxLog.biome($0) }
        if let b = biome { biomeNow = b }
        var aura = (line != nil && (clipper != nil || equipAura != nil)) ? RobloxLog.aura(line!) : nil
        if aura == "_None_" && (lastAura == nil || mono() - joinedAt < Macro.JOIN_NONE_S) {
            aura = nil                                   // title screen after a join, not a roll
        }
        if let a = aura { auraLogged = (a, wall()) }
        if let a = aura, a != lastAura {
            let kept = equipAura
            let same = { (other: String?) -> Bool in
                guard let o = other, !o.isEmpty else { return false }
                return Auras.norm(a) == Auras.norm(o)
            }
            let huntAura = ui { $0.huntAura.trimmed }
            let ours = hunting || (same(huntAura) && mono() - huntEnd < 300)              // a late hunt line
                || (same(kept) && mono() - equipBusyAt < 120)
                || ((same(Macro.ABYSSAL) || same(kept)) && mono() - abyssalAt < 120)
                || worn.contains(Auras.norm(a))                                           // worn before: put back on, not rolled
            worn.formUnion([Auras.norm(a), Auras.norm(lastAura ?? "")])
            if clipper != nil && ui({ $0.clipOn }) && lastAura != nil && a != "_None_" && !ours { clipAura(a, line ?? "") }
            if let k = kept, !hunting, Auras.norm(a) != Auras.norm(k) {     // Player Hunt wears its own aura
                Log.note("equip", "aura_changed worn=\"\(a)\" reequip=\"\(k)\"")
                if equipDue == nil { equipDue = max(mono(), equipBusyAt + Macro.EQUIP_GAP_S) }
            }
            lastAura = a
        }
        if let change = watcher.feed(biome) {
            let (name, alert) = change
            Log.note("biome", "biome_start biome=\"\(name.pretty)\"")
            biomeAt = wall()
            runeBiomeChanged(name)
            popBiomeChanged(name)
            appendHistory(name)
            let server = serverLink.isEmpty ? Settings.load().string("private_server") : serverLink
            if !QuestBoard.inPublic, let ping = Discord.biomePing(name, alert: alert) { Discord.biome(url, name, ping: ping, server: server, running: running ? wall() - runWall : nil,
                          here: running ? mono() - joinedAt : nil,
                          shot: !url.isEmpty && Discord.CONCERTS[name] != nil ? Game.shotPNG() : nil) }   // public: nobody wants the link
            DispatchQueue.main.async { [weak self] in self?.biomeText = name.pretty }
            setPhase(name.pretty, Discord.isRare(name) ? Theme.accent : Theme.dim)
        }
        return lastAura
    }

    private func clipAura(_ aura: String, _ line: String) {
        let n = Auras.rarity(aura, biomeNow, line)
        if let n = n, n < clipMin { return }
        let odds = n.map { "1 in \(formatThousands($0))" } ?? "rarity unknown"
        Log.note("clip", "clip_start aura=\"\(aura)\" rarity=\(n.map { "\($0)" } ?? "unknown")")
        setPhase("\(aura) rolled - clipping", Theme.good)
        let colour = Discord.CLIP_COLOURS.first { (n ?? 0) >= $0.0 }?.1 ?? Discord.INFO
        guard let c = clipper else { return }
        let shot = c.shot(wall())
        let biome = biomeNow
        c.clip(aura) { [weak self] path in
            guard let self = self, let p = path else { return }
            let how = p == "hotkey" ? "Clipped using hotkey" : "clips/\((p as NSString).lastPathComponent)"
            Discord.event(self.url, "Aura Clipped - \(aura)", "", colour, area: "Clip",
                          fields: [("Rarity", odds, true), ("Biome", biome.pretty.isEmpty ? "-" : biome.pretty, true),
                                   ("Clip", how, true)], shot: shot)
        }
    }

    // MARK: window actions

    /// Turn what was typed into a real aura name (typos, partial, any case).
    @discardableResult
    func correctAura(quiet: Bool = false) -> String? {
        let typed = prefs.equipName.trimmed
        if typed.isEmpty {
            equipHint = "Type an aura name"
            return nil
        }
        guard let name = Equip.resolve(typed) else {
            equipHint = "No aura found. Type more of its name"
            return nil
        }
        if name != typed {
            prefs.equipName = name
            if !quiet { Log.note("equip", "\"\(typed)\" read as \(name)") }
        }
        equipHint = ""
        return name
    }

    func openClips() {
        try? FileManager.default.createDirectory(atPath: Paths.clipDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: Paths.clipDir))
    }

    func openAppFolder() {
        Paths.ensureAppDir()
        NSWorkspace.shared.open(URL(fileURLWithPath: Paths.appDir))
    }

    /// The next key combo pressed becomes the clip key.
    func setClipKeys(_ done: @escaping (String?) -> Void) {
        if capturingKeys { return }
        if running {
            Alerts.info("Clip key", "Stop MMacro first, then set the clip key.")
            done(nil)
            return
        }
        capturingKeys = true
        runInBackground("mmacro.capture") { [weak self] in
            let got = ClipKeys.capture()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.capturingKeys = false
                var key = got
                if let g = got {
                    do { _ = try ClipKeys.parse(g) } catch {
                        Alerts.warn("Clip key not set", "\(error)")
                        key = nil
                    }
                }
                if let k = key {
                    self.prefs.clipKeys = k
                    Log.note("clip", "clip key set to \(k)")
                }
                done(key)
            }
        }
    }

    // MARK: Start / Stop

    func start() {
        if running { return }
        refreshPermissions()
        if !Input.trusted || !ScreenCapture.allowed {
            setPhase("MMacro needs Accessibility and Screen Recording", Theme.bad)
            refused("MMacro needs two permissions to see and play Roblox:\n\n"
                    + "  - Accessibility (to press keys and click)\n  - Screen & System Audio Recording (to see the game)\n\n"
                    + "Turn both on for MMacro in System Settings > Privacy & Security, then press Start again.")
            if !Input.trusted { Input.askTrust() }
            if !ScreenCapture.allowed { ScreenCapture.ask() }
            return
        }
        ran = true
        startedAt = mono()
        stopWhy = ""
        gaveUp = ""
        closeAfter = false
        DiscordBot.shared.pausedUntil = 0               // any Start ends a Discord pause
        serverLink = Game.tidyLink(prefs.server)
        prefs.server = serverLink
        reconnectOn = prefs.autoReconnect
        walkAbyssal = prefs.walkAbyssal
        fishVip = prefs.fishVip
        played = false
        brUsed = nil                                    // SC/BR cooldowns carry over from the last Start
        brRetry = false
        itemsHeld = false
        idleOnly = idleNow()
        browserRejoin = prefs.rejoinBrowser
        pace = prefs.pace
        if reconnectOn && Game.deeplink(serverLink) == nil {
            setPhase("Auto Reconnect needs a private server link", Theme.bad)
            refused("Auto Reconnect needs a private server link. Paste it on the Discord page, or turn Auto Reconnect off.")
            return
        }
        merchantDetect = prefs.merchantOn
        if merchantDetect && !MerchantCache.cacheFound() {
            setPhase("Merchant Detection can't find a Roblox file", Theme.bad)
            refused(Macro.NO_CACHE)
            return
        }
        collect = prefs.collectOn
        if collect && !merchantDetect {
            setPhase("Auto Merchant Buying needs Merchant Detection", Theme.bad)
            refused("Auto Merchant Buying needs Merchant Detection. Turn it on on the Merchant page.")
            return
        }
        wanted = prefs.wantedItems
        collectNames = prefs.collectFrom
        merchantDue = nil
        prefs.save()
        url = Discord.cleanURL(prefs.webhook)
        useItems = prefs.autoItems
        Background.set(prefs.bgOn)
        if prefs.bgOn, let w = Roblox.window(), Roblox.fullscreen(w) {
            notice("Background mode: Roblox is full screen, in a Space of its own. A window behind yours works better "
                   + "(it is resized when the run starts)", Theme.bad, ms: 9000)
        }
        runeBiomes = []                                 // the Cursed Rune Fragment went with Halloween
        holdBiomes = prefs.holdBiomes
        questOn = prefs.questOn
        questLook = 0
        questStart()
        chaliceOn = prefs.chaliceOn
        chalicePicked = prefs.chaliceBiomes
        chaliceTries = [:]
        chaliceAt = 0
        biomeNow = Grail.currentBiome()                 // a biome already on at Start isn't counted as new
        runeWait = Double(prefs.runeDelay)
        runeDue = nil
        selectorBiome = prefs.selectorOn ? prefs.selectorPick : nil
        selectorDue = selectorBiome != nil ? mono() : nil
        selectorRefused = 0
        selectorMissed = 0
        selectorStray = 0
        craftList = prefs.craftOn && !prefs.craftHp ? prefs.craftNames : []
        craftDue = craftList.isEmpty ? nil : mono()
        craftAgain = nil
        craftTurn = 0
        craftStage = nil
        craftAt = 0
        craftShort = 0
        craftReadd = prefs.craftReadd
        craftEveryMin = prefs.craftMinutes
        memoryOn = prefs.memoryOn
        memoryDue = memoryOn ? mono() + Macro.memoryLeft(Settings.load()["memory_at"]) : nil
        memoryFails = 0
        fischlDue = prefs.fischlOn ? mono() + Macro.memoryLeft(Settings.load()["fischl_at"], cap: Macro.FISCHL_EVERY_S + 120) : nil
        dailyqDue = 0                                   // a look soon after Start
        dailyqLook = 0
        dailyqDot = 0
        dailyqSeen = Macro.dailyqToday()
        blessDue = 0
        abyssalOn = false
        abyssalRetry = 0
        craftBuy = prefs.craftBuyLucky
        if prefs.craftHp {
            if prefs.fishOn || !craftBuy {
                craftStage = "cauldron"
            } else {
                Log.note("craft", "WARN craft_hp_off reason=\"buying Lucky Potions needs Auto fishing\"")
                notice("Auto Heavenly Potion is off until Start is pressed again. Buying Lucky Potions needs Auto Fishing. "
                       + "Turn Auto Fishing on, or turn Buy Lucky Potions off", Theme.bad, ms: 9000)
            }
        }
        popList = prefs.popItems
        popDue = nil
        popLeft = nil
        popBiomes = prefs.popOn ? Set(popList.keys) : []
        clipMin = Macro.clipFloor(prefs.clipFrom)
        clipper = nil
        if prefs.clipOn && prefs.clipKeyOn {
            do {
                clipper = try KeyClipper(keys: prefs.clipKeys, say: { Log.note("clip", $0) })
            } catch {
                Log.note("clip", "the clip key cannot be pressed (\(error)): no clips this run")
            }
        } else if prefs.clipOn {
            clipper = Clipper(say: { Log.note("clip", $0) }, height: Clipper.height(prefs.clipQuality) ?? Clipper.HEIGHT)
        }
        clipper?.start()
        equipAura = prefs.equipOn ? correctAura() : nil
        if prefs.equipOn && equipAura == nil {
            Log.note("equip", "no aura in the list to keep equipped: Keep an aura equipped is off this run")
        }
        equipDue = equipAura != nil ? mono() : nil      // check once at start
        crackOn = prefs.edenOn
        inDimension = !crackOn
        edenLeave = prefs.edenLeave
        edenBack = crackOn ? "to Eden's dimension at Start" : ""      // after the walks due at Start
        crackAt = 0
        crackFails = 0
        runWall = wall()
        equipBusyAt = -Macro.EQUIP_GAP_S
        equipFails = 0
        startBiomes(url)
        running = true
        stopping = false
        atCauldron = false
        craftPosted = -1e9
        runInBackground("mmacro.run") { [weak self] in self?.guardRun() }
        if craftStage != nil || !craftList.isEmpty {
            runInBackground("mmacro.crafted") { [weak self] in self?.watchCrafted() }
        }
    }

    /// Seconds until Memory Match is back from a saved time, 0 if past or unknown.
    static func memoryLeft(_ at: Any?, cap: Double = MEMORY_EVERY_S) -> Double {
        guard let t = (at as? NSNumber)?.doubleValue else { return 0 }
        let left = t - wall()
        return left > 0 && left <= cap ? left : 0
    }

    /// The daily quests' day number: they change for everyone at midnight UTC.
    static func dailyqToday() -> Int { Int(((utcNow() - DAILYQ_NEW_S) / 86400).rounded(.down)) }

    /// Why Start was refused, one box at a time.
    func refused(_ why: String) {
        let text = why.capitalisedFirst
        gaveUp = "Cannot start: " + (text.components(separatedBy: "\n").first ?? text)      // the Discord bot shows this
        notice("Cannot start: " + (text.components(separatedBy: "\n").first ?? text), Theme.bad, ms: 8000)
        if !fromDiscord { Alerts.warn("Cannot start", text) }
    }

    /// close: Roblox closes too, once the run has ended.
    func stop(_ why: String = "Stop pressed", close: Bool = false) {
        if close && !running {
            runInBackground("mmacro.close") { [weak self] in self?.shutRoblox() }
            return
        }
        if close { (closeAfter, reopening) = (true, rejoining) }
        if restartRun { stopWhy = "" }                  // Stop beats a restart that was about to happen
        if stopWhy.isEmpty { stopWhy = why }
        Log.note("run", "stop_pressed why=\"\(stopWhy)\"")
        startAgain = false
        restartRun = false
        Game.ABORT = true
        biomeStop?.set = true
        setPhase("stopping", Theme.bad)
        stopping = true
        runInBackground("mmacro.release") { Input.releaseAll() }
    }

    private func shutRoblox() {
        var gone = Roblox.close()
        let end = mono() + (reopening ? 20 : 0)
        while mono() < end {                            // a rejoin was cut short: its launcher can still open Roblox
            rest(1)
            gone = Roblox.close()
        }
        Log.note("run", "closed_roblox for=pause gone=\(gone)")
        reopening = false
    }

    /// Quitting: let go of every key. The block stays: taken out, Roblox loads a merchant while MMacro is closed and
    /// Start must reopen it.
    func shutdown() {
        closing = true
        biomeStop?.set = true
        prefs.save()
        blockOn = false
        blockLock.lock()
        if prefs.merchantOn {
            try? unblock(MerchantCache.OLD_FILES)
        } else if !blocked.isEmpty || !cache.ours.isEmpty {
            try? unblock(MerchantCache.allFileKeys.union(MerchantCache.OLD_FILES))
        }
        blockLock.unlock()
        MerchantCache.dropCopies()
        DiscordBot.shared.stop()
        Game.ABORT = true
        Background.set(false)
        Input.releaseAll(focus: false)
    }

    private func idle() {
        Background.set(false)                           // your app back in front
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.running = false
            self.stopping = false
            if self.keyStop {
                self.keyStop = false
                self.notice("MMacro: stopped", Theme.dim)
            }
            if self.startAgain {
                self.startAgain = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.start() }
            } else if self.phase == "stopping" {
                self.setPhase("idle", Theme.dim)
            }
        }
    }

    /// Runs until Stop; restarts after a crash.
    private func guardRun() {
        IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                    IOPMAssertionLevel(kIOPMAssertionLevelOn), "MMacro is running" as CFString, &awake)
        defer {
            IOPMAssertionRelease(awake)
            if stopWhy.isEmpty { stopWhy = "run ended by itself (see logs.txt)" }
            biomeStop?.set = true
            clipper?.stop()
            if closeAfter { shutRoblox() }              // still "running" till it is closed, so a new Start waits
            idle()
        }
        var k = 0
        while true {
            let ok = play()
            if !ok {                                   // play() reports a crash as false
                Input.releaseAll()
                if Game.ABORT && !restartRun { return }
                if !restartRun {
                    let wait = Macro.CRASH_WAITS[min(k, Macro.CRASH_WAITS.count - 1)]
                    tell("MMacro crashed", "Starting again in \(Int(wait))s", Discord.BAD)
                    if !nap(wait) { return }
                }
            } else if !restartRun {
                return
            }
            if restartRun {                            // watchdog restart: straight back in
                restartRun = false
                startAgain = false
                Input.releaseAll()
                Log.note("run", "WARN run_restart reason=stall")
                stopWhy = ""
            }
            k += 1
        }
    }

    /// Sleep that answers Stop (and `halt`). False if stopped.
    @discardableResult
    func nap(_ seconds: Double, _ halt: () -> Bool = { Game.ABORT }) -> Bool {
        let end = mono() + seconds
        while mono() < end {
            beat = mono()
            if halt() { return false }
            rest(0.2)
        }
        return !halt()
    }

    private var halt: () -> Bool { { [unowned self] in Game.ABORT || self.needRejoin != nil } }
    private var busy: () -> Bool {
        { [unowned self] in Game.ABORT || self.needRejoin != nil || self.merchantDue != nil || self.popDue != nil }
    }

    /// One run. True when it ended normally (Stop or the watchdog), false when it gave up and should start again.
    private func play() -> Bool {
        Game.ABORT = false
        Game.freshSession()
        Game.setPace(pace)
        ScreenCapture.shared.fps = ui({ $0.fishOn }) ? 60 : 30
        let run = Stats.Run(mono())
        stats = run
        let runThread = Thread.current
        Log.hook = { [weak self] tag, msg in
            // the run thread saying something is alive: the stall watchdog only fires on a hung call
            if Thread.current == runThread && !msg.hasPrefix("WARN") && !msg.hasPrefix("ERROR") { self?.beat = mono() }
            let got = Stats.countsFor(tag, msg)
            let reads = Stats.readingsFor(tag, msg)               // the sell step's reads: points/h from the first sale
            if got.isEmpty && reads.isEmpty { return }
            run.add(got)
            for v in reads { run.points(v) }
            DispatchQueue.main.async { self?.statsTick += 1 }
        }
        Log.note("run", "run_start device=\"\(deviceLine())\"")
        joinedAt = mono()
        movedAt = joinedAt                              // wherever Start finds the character: not known at spawn
        needRejoin = nil
        outSince = nil
        Game.alignFails = 0                             // the last run's strikes would close a healthy game
        let w = Watch()
        w.poll()
        watch = w
        if !Roblox.running() {
            needRejoin = "Roblox is not running"
        } else if merchantDetect && reconnectOn && loadedAlready() {
            Log.note("merchant", "WARN merchant_preloaded action=reopen_roblox at=start")
            notice(Macro.MERCHANT_REOPEN_TOAST, Theme.accent, ms: 8000)
            Roblox.close()
            needRejoin = "a merchant was loaded before the block"
        }
        gotPastBlock = false
        runID += 1
        beat = mono()
        if !readyToPlay(runID) {
            Input.releaseAll()
            return true
        }
        fitRoblox()
        if needRejoin == nil { dailyLater() }             // joined by hand before Start

        let seer: Eden.Watcher? = ui({ $0.edenOn }) ? Eden.Watcher() : nil
        var afkDue = mono() + Macro.AFK_EVERY_S
        var strayDue = mono() + Macro.STRAY_EVERY_S
        dailyAt = Macro.nextDaily()
        let halt = self.halt, busy = self.busy
        // only a merchant presses Exit; everything else waits for the fish on the line
        let catching = { [unowned self] in halt() || self.merchantDue != nil }
        let fishingNow = { [unowned self] in self.fisher.map { $0.atSpot && $0.lineOut } ?? false }
        if ui({ $0.fishOn }) {
            let (vip, all, full) = ui { ($0.fishVip, $0.fishSellAll, $0.fishFullCheck) }
            let (every, amount) = ui { ($0.sellEvery, $0.sellAmount) }
            fisher = Fisher(vip: vip, sellEvery: full ? 0 : every, sellAmount: amount, sellAll: all, fullCheck: full,
                            say: { Log.note("fishing", $0) }, report: { [weak self] in self?.postFishing($0) })
            fisher?.alive = { [weak self] in self?.beat = mono() }
            fisher?.shopList = { Fishing.shopWanted(Settings.load()) }
            fisher?.slowDown = { [weak self] h in _ = self?.keptOff(h) }      // on again after the first catch, by the main loop
            fisher?.joined = { [weak self] in
                guard let self = self else { return 0 }
                return self.spawnAt > self.movedAt ? self.spawnAt : 0
            }
            let shape = FishingPaths.walks()?.shape
            Log.note("fishing", "walk_paths " + (shape.map { "imported shape=\($0)" } ?? "builtin"))
        } else {
            fisher = nil
        }
        var statsDue = mono() + Macro.STATS_FIRST_S
        fisher?.cut = { [weak self] in
            guard let self = self, let due = self.runeDue, mono() >= due else { return "" }
            return "a Cursed Rune Fragment is due"
        }
        setPhase("running", Theme.good)
        defer {
            statsTurn(final: true)
            Log.hook = nil
        }
        while !Game.ABORT {
            // Each pass gets its own autorelease pool: this thread never returns to a run loop, so without it
            // everything autoreleased (screen grabs, OCR, window lists) piled up for the whole run.
            let ended = autoreleasepool { () -> Bool in
                beat = mono()                                   // the watchdog is for a hung call
                if let why = needRejoin {
                    merchantDue = nil                           // merchant is gone with the old server
                    if why != Macro.REOPEN_WHY { merchantPosted = [:] }      // same server after a reopen: seen already
                    fisher?.hold = false
                    fisher?.pause = false
                    if !reconnect() {
                        Log.note("run", "ERROR run_stop reason=\"could not get back in\"")
                        tell("Could not get back in", "MMacro stopped", Discord.BAD, "Connection")
                        return true
                    }
                    joinedAt = mono()
                    spawnAt = joinedAt
                    gotPastBlock = false                        // fresh Roblox
                    inDimension = false                         // new servers start in the main dimension
                    fitRoblox()
                    fisher?.lost()
                    if crackOn { (edenBack, crackAt) = ("back to Eden's dimension after the rejoin", 0) }
                }
                if gotPastBlock && merchantDetect && reconnectOn && merchantDue == nil && !(fisher?.lineOut ?? false)
                    && !Macro.stays(biomeNow) {
                    gotPastBlock = false
                    Log.note("merchant", "WARN merchant_preloaded action=reopen_roblox at=run")
                    notice(Macro.MERCHANT_REOPEN_TOAST, Theme.accent, ms: 8000)
                    Roblox.close()
                    rest(Game.CLOSED_SETTLE_S)                  // closing Roblox can swallow it
                    needRejoin = Macro.REOPEN_WHY
                    return false
                }
                checkInGame()
                if fisher == nil && Game.alignFails >= Fishing.ALIGN_REJOIN && reconnectOn && needRejoin == nil
                    && !Macro.stays(biomeNow) && mono() - stuckAt > Macro.STUCK_REJOIN_S {     // with fishing on, the fisher asks for this
                    stuckAt = mono()
                    Roblox.close()
                    needRejoin = "Collection would not open or shut \(Game.alignFails) times in a row"
                }
                if needRejoin != nil { return false }
                // not fishing: Roblox may be behind your windows (Background mode sees it there anyway), or you may be playing in it
                let shown = fisher != nil || Background.on || (Roblox.inFront() && Macro.userIdle() >= Macro.STRAY_QUIET_S)
                if mono() >= strayDue && !busy() && !fishingNow() && shown {
                    strayDue = mono() + Macro.STRAY_EVERY_S
                    closeStrays()
                }
                if crackOn && needRejoin == nil && !halt() && merchantDue == nil {
                    edenBiomeTurn(halt)         // before Auto pop: a picked biome's potions go on in the main world
                }
                if let pop = popDue, needRejoin == nil, fishingNow() {
                    if let f = fisher, !f.pause {               // land this fish first
                        f.pause = true
                        Log.note("pop", "wait_for_catch biome=\"\(pop.pretty)\"")
                    }
                } else if let pop = popDue, needRejoin == nil {
                    if fisher != nil { dropFishing(halt, "fishing_dropped for=pop biome=\"\(pop.pretty)\"") }
                    shutSelector()
                    popTurn(halt)
                    fisher?.lost()
                    return false
                }
                if let m = merchantDue, mono() - merchantAt > Macro.MERCHANT_STALE_S {
                    Log.note("merchant", "WARN merchant_stale name=\"\(m)\" age_s=\(Int(mono() - merchantAt)) "
                             + "limit_s=\(Int(Macro.MERCHANT_STALE_S)) action=skip")
                    merchantDue = nil
                }
                if let m = merchantDue, needRejoin == nil {
                    if fisher != nil { dropFishing(halt, "fishing_dropped for=merchant name=\"\(m)\"") }
                    shutSelector()
                    merchantTries += 1
                    if collectMerchant(m, halt) != false || merchantTries >= Macro.MERCHANT_TRIES {
                        merchantDue = nil
                        merchantTries = 0
                    }
                    movedAt = mono()                            // a merchant teleport or walk
                    fisher?.lost()
                    return false
                }
                if mono() >= statsDue && !busy() {
                    statsDue = mono() + Macro.STATS_EVERY_S
                    statsTurn(read: shown && !(fisher?.lineOut ?? false))
                }
                if useItems && !Game.ABORT && itemsDue() {
                    betweenFish(busy, "items", "SC/BR due") { self.spendItems() }
                }
                if let due = runeDue, mono() >= due, !busy() {
                    betweenFish(busy, "rune", "Cursed Rune Fragment due") { self.runeTurn() }
                }
                if let due = selectorDue, mono() >= due, !busy(), itemHold() == nil,
                   !selectorLanded() {
                    betweenFish(busy, "selector", "Biome Selector due") { self.selectorTurn() }
                }
                if Macro.utcNow() >= dailyAt && !busy() && shown {
                    betweenFish(busy, "daily", "daily rewards reset") { self.dailyResetTurn() }
                }
                if Game.afterAlign != nil && mono() >= dailyBy && !busy() && !fishingNow() {
                    Game.afterAlign = nil
                    claimDaily()
                }
                if abyssalOn && !busy() && mono() >= abyssalRetry {        // a walk cut short (merchant) left it on
                    betweenFish(busy, "equip", "taking Abyssal Hunter off") { self.abyssalOff(busy) }
                }
                let now = mono()
                if craftStage == "buy", let f = fisher, f.toBuy == nil, f.bought != nil {
                    luckyDone(busy)                             // bought on a sell trip
                } else if craftStage == "buy", fisher != nil, now >= craftAt, !busy() {
                    if Fishing.affords("Lucky Potion", Macro.CRAFT_LUCKIES) == false {      // no walk for a buy it can't pay
                        Log.note("craft", "lucky_buy_waiting reason=\"not enough fish points\" points=\(Int(Fishing.knownPoints ?? 0)) "
                                 + "recheck_s=\(Int(Macro.CRAFT_POINTS_S))")
                        craftAt = now + Macro.CRAFT_POINTS_S
                    } else {
                        betweenFish(busy, "craft", "buying Lucky Potions") { self.luckyTurn(busy) }
                    }
                }
                if ((craftStage == "cauldron" && now >= craftAt) || (craftDue.map { now >= $0 } ?? false) || (craftAgain != nil && now >= craftAt))
                    && !busy() {
                    betweenFish(busy, "craft", "to Stella's cauldron") { self.cauldronTurn(busy) }
                }
                if let due = equipDue, mono() >= due, !busy() {
                    betweenFish(busy, "equip", "putting \(equipAura ?? "the aura") back on") { self.equipTurn() }
                }
                if let due = memoryDue, mono() >= due, !busy(), memoryOn {
                    betweenFish(busy, "memory", "Memory Match due") { self.memoryTurn(busy, halt) }
                }
                if let due = fischlDue, mono() >= due, !busy(), ui({ $0.fischlOn }) {
                    betweenFish(busy, "fischl", "Fischl shop due") { self.fischlTurn(busy) }
                }
                let (dailyq, bless, blessEvery) = ui { ($0.dailyqOn, $0.blessOn, Double($0.blessMinutes) * 60) }
                if dailyq && !busy() && Macro.dailyqToday() > dailyqSeen && !Macro.stays(biomeNow) {
                    betweenFish(busy, "dailyq", "new daily quests") { self.dailyqNewDay() }
                }
                if dailyq && !busy() && mono() >= dailyqLook {
                    let t = mono()
                    if t >= dailyqDue || (t >= dailyqDot && Roblox.inFront() && QuestBoard.badge(2)) {
                        betweenFish(busy, "dailyq", "Daily Quests") { self.dailyqTurn(busy) }
                    } else {                                    // not while due: it waits for the fish to land
                        dailyqLook = t + Macro.QUEST_LOOK_S
                    }
                }
                if bless && !busy() {
                    blessDue = min(blessDue, mono() + blessEvery)       // fewer minutes picked mid-run count at once
                    if mono() >= blessDue && blessHere() {
                        betweenFish(busy, "bless", "obby blessing due") { self.blessTurn(busy) }
                    }
                }
                chaliceOn = ui { $0.chaliceOn }
                if chaliceOn && !busy() && !chaliceWanted().isEmpty {
                    betweenFish(busy, "chalice", "Chalice boost") { self.chaliceTurn(busy) }
                }
                let wantQuests = ui { $0.questOn }
                questOn = wantQuests
                if wantQuests != questWasOn {                    // on at Start or switched on mid-run: go soon
                    questWasOn = wantQuests
                    questDue = wantQuests ? mono() : nil
                }
                if wantQuests && !busy() && mono() >= questLook {
                    questLook = mono() + Macro.QUEST_LOOK_S
                    if (questDue.map { $0 > mono() } ?? true) && Roblox.inFront() && QuestBoard.badge() {     // not another app's red badge
                        Log.note("quest", "quest_dot_seen")
                        questDue = mono()
                        questLookBoard = true
                    } else if !QuestBoard.waiting.isEmpty && QuestBoard.waitsFor(biomeNow.isEmpty ? Grail.currentBiome() : biomeNow) {
                        Log.note("quest", "resonance_biome_started biome=\(biomeNow)")
                        grailWait = nil
                        questDue = mono()
                    }
                }
                if let due = questDue, mono() >= due, !busy(), wantQuests {
                    let held = boardWait()
                    if held > 0 {
                        questDue = mono() + held
                        Log.note("quest", "quest_board_capped wait_s=\(Int(held))")
                    } else {
                        betweenFish(busy, "quest", "Quest Board due") { self.questTurn(busy) }
                    }
                }
                if crackOn && !busy() { crackBack(halt) }       // after the walks due: they start in the main world
                if let s = seer, needRejoin == nil, s.seen() {
                    edenFound()
                    movedAt = mono()
                    afkDue = mono() + Macro.EDEN_AFK_REST_S
                    nap(Eden.COOLDOWN_S, busy)
                    fisher?.lost()
                }
                if let f = fisher, !catching(), !busy() || fishingNow() {
                    if f.pause && !f.lineOut {                  // stale: what asked isn't due (biome ended)
                        f.pause = false
                        f.recast = f.atSpot
                    }
                    let walks = f.rejoin == nil                 // a step walks to the spot or fishes there: off the pad
                    _ = f.step(fishingNow() ? catching : busy, Macro.LOOK_EVERY_S * 4)
                    if walks { movedAt = mono() }
                    if Input.missed > 0 && !Roblox.inFront() {
                        Log.note("fishing", "keys were refused (Roblox not in front): walking back")
                        Input.missed = 0
                        f.lost()
                        nap(Macro.LOOK_EVERY_S)
                    }
                    if let why = f.rejoin, !Macro.stays(biomeNow) {      // a rejoin would lose the biome
                        f.rejoin = nil
                        if reconnectOn {
                            Roblox.close()
                            needRejoin = why
                        } else {
                            Log.note("fishing", "WARN rejoin_skipped why=\"\(why)\" reconnect=false")
                        }
                    }
                    beat = mono()
                    return false
                }
                if ui({ $0.antiAfk }) && mono() >= afkDue && needRejoin == nil {
                    afkDue = mono() + (jump() ? Macro.AFK_EVERY_S : Macro.AFK_RETRY_S)
                }
                Background.waiting()                            // only watching now: your app can come back
                nap(Macro.LOOK_EVERY_S)
                return false
            }
            if ended { break }
        }
        Input.releaseAll()
        if restartRun {
            Log.note("run", "run_end reason=stall")
            return true
        }
        Log.note("run", "run_end stop_pressed=\(Game.ABORT)")
        return true
    }

    /// A jump while you use the Mac: waits for a pause in your typing, Roblox comes forward for a moment,
    /// then the app you were using gets focus back.
    private func jump() -> Bool {
        guard Roblox.window() != nil else {
            Log.note("run", "WARN afk_jump_skipped why=\"no Roblox window\"")
            return false
        }
        let end = mono() + Macro.AFK_WAIT_S
        while !Roblox.inFront() && Macro.userIdle() < Macro.AFK_QUIET_S && mono() < end {
            if !nap(0.5, { Game.ABORT }) { return false }
        }
        let behind = !Roblox.inFront()
        let was = onMain { NSWorkspace.shared.frontmostApplication }
        if Roblox.takeForeground(tries: 2) != nil {
            Log.note("run", "afk_jump background=\(behind)")
            Input.tap(" ", gap: 0.2)
            Input.tap(" ")
            if behind { giveBack(was) }
            return true
        }
        Log.note("run", "WARN afk_jump_skipped why=\"Roblox would not come forward\" again_s=\(Int(Macro.AFK_RETRY_S)) "
                 + "front=\"\(was?.localizedName ?? "unknown")\"")
        return false
    }

    /// Give focus back to the app you were using after Roblox had it. Always on for the AFK jump; with Background
    /// mode, after every input burst. Never gives back to MMacro itself.
    private func giveBack(_ app: NSRunningApplication?) {
        if Background.on { return Background.giveBack() }   // it kept your app and pointer itself
        guard let app = app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        rest(0.2)
        _ = onMain { app.activate() }
    }

    /// Seconds since your last key press or click.
    static func userIdle() -> Double {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    /// Post Eden, then go sign the contract.
    private func edenFound() {
        let halt = self.halt
        let (ping, record, path) = ui { ($0.edenPing, $0.edenRecord, $0.edenPath) }
        Log.note("eden", "eden_seen")
        setPhase("Eden on screen", Theme.good)
        Roblox.takeForeground(tries: 2)
        if record { runInBackground("mmacro.edenrec") { Eden.record(Eden.RECORD_S, halt) } }
        Discord.shot(url, "Eden Detected", Discord.GOOD, ping: ping, area: "Eden")
        if !nap(Eden.SETTLE_S, halt) { return }
        let began = mono()
        var go = 0
        while !halt() {
            go += 1
            let tried = mono()
            if edenTry(path, go, halt) {
                Log.note("eden", "contract signed (go \(go))")
                Discord.shot(url, "Eden Obtained", Discord.GOLD, ping: ping, area: "Eden")
                return
            }
            if halt() { return }
            if path && mono() - began >= Macro.EDEN_GIVE_UP_S {
                Log.note("eden", "no contract in \(Int(Macro.EDEN_GIVE_UP_S) / 60) minutes: giving up")
                tell("Eden Contract not seen", "Looked for \(Int(Macro.EDEN_GIVE_UP_S) / 60) minutes, so MMacro stopped trying", Discord.BAD, "Eden")
                return
            }
            Log.note("eden", "the contract never showed (go \(go)): trying again")
            if go == 1 { tell("Eden Contract not seen", "Trying again every \(Int(Macro.EDEN_RETRY_S))s", Discord.BAD, "Eden") }
            if !nap(max(0, Macro.EDEN_RETRY_S - (mono() - tried)), halt) { return }
        }
    }

    /// One go at the contract. Later goes reset first, so a Portable Crack brings us back.
    private func edenTry(_ path: Bool, _ go: Int, _ halt: @escaping () -> Bool) -> Bool {
        let missedBefore = Input.missed
        if path {
            if go > 1 {
                if !Fishing.respawn(halt) { return false }
                inDimension = false                         // a reset leaves Eden's dimension
            }
            if !inDimension && !useCrack(halt, "the Eden walk starts at its spawn (go \(go))") { return false }
            if !Game.alignCamera(halt) {
                Log.note("eden", "Collection did not square the camera up: not walking")
                return false
            }
            Eden.tilt()
            Log.note("eden", "walking the path (go \(go))")
            Eden.walk(halt)
            rest(0.5)
        }
        if halt() { return false }
        Input.keyDown("e")
        rest(0.1)
        Input.keyUp("e")
        if Input.missed > missedBefore {
            Log.note("eden", "not this go: Roblox was not in front, so keys were not sent")
            return false
        }
        if !nap(Eden.TALK_S, halt) { return false }
        if !Game.pressPoint("contract", settle: 0.2) {
            Log.note("eden", "the Contract button was not pressed: press Set Contract on the Eden tab")
            return false
        }
        return Eden.signed(halt)
    }

    /// Flags disconnects, sleeps and stalls while a run is going.
    private func watchConnection(_ id: Int) {
        var last = wall(), summed = mono()
        while running && !closing && id == runID {
            autoreleasepool {
                summed = summaryDue(summed)
                let gap = wall() - last
                last = wall()
                if gap > Macro.SLEPT_S {
                    beat = mono()                               // lid shut, Sleep, flat battery: not a stall
                    Log.note("run", "the Mac was asleep for \(pyRound(gap / 60)) minutes: nothing ran")
                    tell("Mac was asleep", "MMacro could not run for \(pyRound(gap / 60)) minutes. It keeps the Mac awake, but not "
                         + "if the lid is closed, Sleep is pressed or the battery runs out", Discord.BAD)
                }
                if let w = watch, !rejoining, needRejoin == nil, !hunting {
                    let why = w.trouble()
                    if w.toldIdle && logTold !== w && Roblox.running() {       // once per client
                        logTold = w
                        notice(Macro.LOG_IDLE_TOAST, Theme.bad, ms: 9000)
                        Discord.event(url, "MMacro can't see biomes or merchants", Macro.LOG_IDLE_TOAST, Discord.BAD, area: "Connection")
                    }
                    if let y = why {
                        needRejoin = y
                        Input.releaseAll()
                    }
                }
                let stall = Macro.STALL_S * Game.LIMIT          // slow PCs take longer over everything
                if mono() - beat > stall && !restartRun && !Game.ABORT {
                    // stuck on something that never ends: abort, guardRun restarts it
                    Log.note("run", "ERROR run_stalled idle_s=\(Int(stall)) action=restart")
                    tell("MMacro got stuck", "Nothing happened for \(pyRound(stall / 60)) minutes, so MMacro is starting again", Discord.BAD)
                    stopWhy = "stuck, restarting"
                    restartRun = true
                    Game.ABORT = true
                }
            }
            rest(Macro.WATCH_EVERY)
        }
    }

    /// True if the log shows we're in game.
    private func connected(_ w0: Watch? = nil) -> Bool {
        let w = w0 ?? Watch()
        w.poll()
        return Roblox.running() && w.state == "joined" && Game.inGame(w)
    }

    /// The open Roblox itself logged that drop and nothing since: it still shows the Disconnected box.
    private func droppedClient(_ w: Watch) -> Bool {
        guard let path = w.path, let pid = Roblox.window()?.pid,
              let started = Roblox.players().first(where: { $0.pid == pid })?.started, started > 0 else { return false }
        let at = RobloxLog.stat(path).mtime
        return wall() - at >= 60 && started < at
    }

    /// Roblox open and connected? Rejoins if not.
    private func readyToPlay(_ id: Int) -> Bool {
        let w = watch ?? Watch()
        var why = w.trouble(quietS: .infinity)
        // old disconnect lines: no Play button = in game; a log quiet this long is not the open client's
        let old = w.path.map { wall() - RobloxLog.stat($0).mtime > Macro.STALE_LOG_S } ?? false
        if let y = why, Roblox.running(), !droppedClient(w), old || Game.findPlay() == nil {
            Log.note("run", "WARN stale_disconnect why=\"\(y)\" in_game=\(!old) action=start")
            why = nil
            w.state = nil
            w.dropped = nil                             // else the watcher rejoins on the old line
        }
        // started only now: it would flag the old line before the check above clears it
        runInBackground("mmacro.connection") { [weak self] in self?.watchConnection(id) }
        if let y = why {
            needRejoin = y
            if !reconnect() {
                tell("Roblox is not ready", y.capitalisedFirst, Discord.BAD, "Connection")
                return false
            }
            joinedAt = mono()
            spawnAt = joinedAt
            if crackOn {                                // a new server starts in the main world
                (inDimension, edenBack, crackAt) = (false, "back to Eden's dimension after the rejoin", 0)
            }
        }
        return true
    }

    /// Resize a windowed Roblox to a known size; never throws.
    private func fitRoblox() {
        if idleOnly { return }
        Roblox.fit { [weak self] m in
            Log.note("window", m)
            if m.contains("fullscreen") { self?.notice(m, Theme.bad, ms: 12000) }
        }
    }

    /// Get back in game. True once in, false only on Stop.
    private func reconnect() -> Bool {
        rejoining = true
        let out = mono()
        defer {
            rejoining = false
            let gone = mono() - out                     // SC/BR cooldowns don't run while out of the game
            itemDue = itemDue.mapValues { $0 + gone }
        }
        let back = reconnectInner()
        if back { Game.alignFails = 0 }                 // a new game gets its own strikes, not a rejoin per miss
        return back
    }

    private func reconnectInner() -> Bool {
        let why = needRejoin
        needRejoin = nil
        outSince = nil
        if (why ?? "").contains("by itself") && connected() && waitInGame() {
            Log.note("connection", "already_in_game why=\"\(why ?? "")\"")
            dailyLater()
            watch = Watch()
            return true
        }
        let isPublic = (why ?? "").hasPrefix(Macro.STILL_PUBLIC)
        // frozen: closed and rejoined even with Auto Reconnect off
        let frozen = (why ?? "").hasPrefix(Watch.FROZEN) && Game.deeplink(serverLink) != nil
        if !reconnectOn && !isPublic && !frozen { return waitForGame(why ?? "") }
        if (why ?? "").hasPrefix("disconnected (") && !Roblox.running() {
            Log.note("connection", "closed_wait wait_s=\(Int(Macro.CLOSED_WAIT_S))")
            if !nap(Macro.CLOSED_WAIT_S) { return false }
        }
        Log.note("connection", "reconnect_start reason=\"\(why ?? "")\"")
        tell("Reconnecting", (why ?? "").capitalisedFirst, Discord.BAD, "Connection")
        var k = -1, noWindow = 0
        while true {
            k += 1
            beat = mono()
            if Game.ABORT { return false }
            var failed = ""
            var ok = Game.rejoin(serverLink, tell: { [weak self] m in
                Log.note("connection", m)
                let words = m.split(separator: " ").map(String.init)
                let event = words.first.map { Log.LEVELS.contains($0) && words.count > 1 ? words[1] : $0 } ?? m
                self?.setPhase("reconnecting - \(event.replacingOccurrences(of: "_", with: " "))", Theme.dim)
            }, stop: { Game.ABORT }, browser: browserRejoin, frozen: k > 0 || isPublic || [Watch.ASKED, Macro.DAILYQ_REJOIN].contains(why ?? "") || (why ?? "").hasPrefix(Watch.FROZEN),
                joinS: k > 0 ? Game.JOIN_SLOW_S : Game.JOIN_S)
            beat = mono()
            if ok && !waitInGame() {
                ok = false
                failed = "not in the game \(Int(Macro.IN_GAME_S)) s after joining"
            }
            watch = Watch()
            if Game.ABORT { return false }
            if ok {
                Log.note("connection", "reconnect_done attempt=\(k + 1)")
                if !craftList.isEmpty && craftDue == nil && running { craftDue = mono() }
                tell("Rejoined the private server", "", Discord.GOOD, "Connection")
                dailyLater()
                return true
            }
            noWindow = Roblox.window() == nil ? noWindow + 1 : 0
            if noWindow >= Macro.NO_WINDOW_TRIES {
                Log.note("connection", "ERROR roblox_never_opened tries=\(noWindow) action=stop")
                stopWhy = "Roblox would not open"
                gaveUp = "Roblox would not open after \(noWindow) tries, so MMacro stopped. Check that Roblox opens on its own "
                    + "(it may need an update or a restart of the Mac), then press Start"
                tell("Roblox would not open", gaveUp, Discord.BAD, "Connection")
                Game.ABORT = true
                return false
            }
            let wait = Macro.REJOIN_WAITS[min(k, Macro.REJOIN_WAITS.count - 1)]
            Log.note("connection", "WARN rejoin_failed attempt=\(k + 1) reason=\"\(failed.isEmpty ? "see above" : failed)\" "
                     + "retry_s=\(Int(wait))")
            tell("Could not rejoin", (failed.isEmpty ? "" : failed.capitalisedFirst + "\n") + "Trying again in \(Int(wait))s",
                 Discord.BAD, "Connection")
            if !nap(wait) { return false }
        }
    }

    /// Reconnect off: wait for the game to come back, pressing Play. False on Stop.
    private func waitForGame(_ why: String) -> Bool {
        Log.note("connection", "auto reconnect is off: waiting for the game to be back (\(why))")
        tell("Disconnected", "Auto Reconnect is off, so MMacro waits for a manual rejoin", Discord.BAD, "Connection")
        var clicked = 0.0
        let w = Watch()                                     // reused: each poll reads only new lines
        while nap(5) {
            if reconnectOn {                                // turned on while waiting
                needRejoin = why.isEmpty ? "disconnected" : why
                return reconnectInner()
            }
            if !Roblox.running() { continue }
            if connected(w) {
                Log.note("connection", "back in the game")
                tell("Back in the game", "", Discord.GOOD, "Connection")
                dailyLater()
                watch = Watch()
                return true
            }
            if Game.findPlay() != nil && mono() - clicked > Macro.PLAY_EVERY_S {
                pressPlay()
                clicked = mono()
            }
        }
        return false
    }

    /// True once in game. No log or no aura counts after 20 s off the title screen.
    private func waitInGame(_ limit: Double = Macro.IN_GAME_S) -> Bool {
        let end = mono() + limit
        var clicked = 0.0
        var clearSince: Double?
        let w = Watch()
        while mono() < end && !Game.ABORT {
            if !Roblox.running() { return false }
            w.poll()
            if w.state == "joined" && Game.inGame(w) { return true }
            if Game.findPlay() != nil || (w.inMenu && wall() - w.menuAt < Game.MENU_S) {
                clearSince = nil
                if mono() - clicked > Macro.PLAY_EVERY_S {
                    pressPlay()
                    clicked = mono()
                }
            } else if w.path == nil || w.state == "joined" {
                clearSince = clearSince ?? mono()
                if mono() - clearSince! > 20 { return true }
            }
            rest(2)
        }
        return false
    }

    /// Click Play where it's seen, else the calibrated spot. Never throws.
    private func pressPlay() {
        if idleOnly { return }
        let at = Game.findPlay()
        if let a = at {
            Input.click(a.0, a.1)
        } else if !Game.pressPoint("play", settle: 1.0) {
            return
        }
        Log.note("connection", "pressed Play (\(at != nil ? "seen" : Game.loadPoints()["play"] != nil ? "Set Play" : "built-in spot"))")
    }

    /// Title screen or stuck load: click Play, and after OUT_S call it a disconnect.
    private func checkInGame() {
        let now = wall(), m = mono()
        if m < lookAt || needRejoin != nil { return }
        lookAt = m + 5
        let w = watch
        let loggedIn = w != nil && w!.path != nil && Game.inGame(w!)
        let menu = w != nil && w!.inMenu && now - w!.menuAt < Game.MENU_S
        let out = Roblox.running() && !loggedIn && (menu || Game.findPlay() != nil)
        if !out {
            outSince = nil
            if played && loggedIn {
                played = false
                dailyLater()
            }
            return
        }
        outSince = outSince ?? m
        if m - playedAt > Macro.PLAY_EVERY_S {
            pressPlay()
            playedAt = m
            played = true
        }
        if m - (outSince ?? m) > Macro.OUT_S {
            Log.note("connection", "not in a game for \(Int(Macro.OUT_S) / 60) minutes")
            outSince = nil
            needRejoin = "not in a game for \(Int(Macro.OUT_S) / 60) minutes"
        }
    }

    private func dailyResetTurn() {
        claimDaily()
        dailyAt = Macro.nextDaily()
        runInBackground("mmacro.clock") { Macro.checkClock() }
    }

    /// Set the internet time offset; says so when the PC clock is a minute or more off.
    static func checkClock() {
        do {
            let off = try syncClock()
            if abs(off) >= 60 {
                Log.note("daily", "WARN pc_clock_off off_s=\(Int(abs(off))) clock=\(off > 0 ? "behind" : "ahead") using=internet_time")
            }
        } catch {
            Log.note("daily", "WARN clock_sync_failed using=pc_clock msg=\"\(error)\"")
        }
    }

    /// Daily rewards after the first camera squaring since joining: the window shows late.
    private func dailyLater() {
        Game.afterAlign = { [weak self] in self?.claimDaily() }
        dailyBy = mono() + Macro.DAILY_LATE_S
    }

    /// Claim daily rewards, after every Play back into the game.
    private func claimDaily() {
        if Game.ABORT || idleOnly { return }
        Game.paced(Game.DAILY_WAIT_S)
        let done = Game.dailyByClicks()
        Log.note("daily", ["claim": "daily_claimed", "claimed": "daily_already_claimed action=closed",
                           Game.DAILY_STUCK: "WARN daily_check_failed"][done ?? ""]
                 ?? "daily_window_missing")
    }

    /// Fishing failsafe screenshot to the webhook.
    private func postFishing(_ detail: String) {
        if url.isEmpty { return }
        Discord.shot(url, "Fishing problem", Discord.BAD, detail: detail, area: "Fishing")
    }

    /// Teleport to the merchant, buy what's wanted, post the shop. False if the shop never opened; nil if nothing ran.
    private func collectMerchant(_ name: String, _ halt: @escaping () -> Bool) -> Bool? {
        let tellLog = { (m: String) in Log.note("merchant", m) }
        setPhase("going to \(name)", Theme.good)
        var moved = true
        var result: Bool?
        defer {
            if !halt() {                                    // undo the tilt: reset, then square the camera
                if moved { _ = Fishing.respawn(halt) }
                Game.alignCamera(halt)
            }
            if moved {
                inDimension = false                         // the teleporter leaves Eden's dimension
                if crackOn { edenBack = "back to Eden's dimension after \(name)" }     // the crack waits while this merchant is retried
            }
        }
        if fisher != nil && !Fishing.respawn(halt) {
            moved = false
            if !halt() && merchantTries >= Macro.MERCHANT_TRIES {
                tell("Could not buy from the merchant", "The Roblox window was not in front", Discord.BAD, "Merchant")
            }
            return false
        }
        Game.tiltUp(halt)                                   // look down from above while at the merchant
        let visit = Merchant.collect(name, wanted[name] ?? [:], halt, tellLog)
        switch visit {
        case .noTeleport, .noShop:
            if case .noTeleport = visit { moved = false }   // no teleport: still where we were
            if !halt() && merchantTries >= Macro.MERCHANT_TRIES {
                tell("Could not open \(name)'s shop", Merchant.why.isEmpty ? "The shop did not open" : Merchant.why,
                     Discord.BAD, "Merchant")
            } else if !halt() {
                tellLog("\(Merchant.why.isEmpty ? "the shop did not open" : Merchant.why): trying again while \(name) is here")
            }
            closeGuis()
            result = false
        case .done(let found, let bought):
            let items = found.sorted { $0.key < $1.key }.map { $0.value }.joined(separator: ", ")
            Discord.shot(url, "\(name)'s Shop", Discord.MERCHANT_COLOURS[name] ?? Discord.GOLD, area: "Merchant",
                         fields: [("For sale", items.isEmpty ? "Could not read the items" : items, false),
                                  ("Bought", bought.isEmpty ? "Nothing" : bought.joined(separator: "\n"), false)])
            rest(1.0)
            Merchant.closeShop()
            result = true
        }
        return result
    }

    /// Portable Crack back to Eden's spawn. True once used.
    private func useCrack(_ halt: () -> Bool, _ why: String) -> Bool {
        let tellLog = { (m: String) in Log.note("eden", m) }
        if let away = Macro.runeBiome(biomeNow, edenLeave) {      // waited out in the main world: crack when it ends
            tellLog("crack_held biome=\"\(away.pretty)\" reason=\"\(why)\"")
            edenBack = why
            return false
        }
        tellLog("crack_use reason=\"\(why)\" biome=\"\(biomeNow.isEmpty ? "unknown" : biomeNow.pretty)\"")
        edenBack = ""
        Merchant.why = ""
        movedAt = mono()                                // to Eden's dimension: not on the spawn pad
        let ok = Merchant.useItem(Macro.CRACK, halt, tellLog) && nap(Macro.CRACK_S, halt)
        inDimension = ok
        if ok {
            crackFails = 0
        } else if !halt() {                             // tried again after 5 min, 10, 20... said once
            let fails = crackFails
            (edenBack, crackFails) = (why, fails + 1)
            crackAt = mono() + Macro.EQUIP_RETRY_S * Double(min(1 << min(fails, 5), 12))
            if fails == 0 {
                tell("Could not use a Portable Crack", Merchant.why.isEmpty ? "Check for one in the inventory" : Merchant.why,
                     Discord.BAD, "Eden")
            }
        }
        return ok
    }

    /// Portable Crack back to Eden's dimension once it is owed and no picked biome is on.
    private func crackBack(_ halt: () -> Bool) {
        if !edenBack.isEmpty && mono() >= crackAt && Macro.runeBiome(biomeNow, edenLeave) == nil { _ = useCrack(halt, edenBack) }
    }

    /// A merchant came or a pop is due: reel in or shut the catch window now, no waiting for the fish.
    private func dropFishing(_ halt: () -> Bool, _ why: String) {
        guard let f = fisher else { return }
        Log.note("fishing", why)
        f.pause = false
        f.hold = false
        if !f.atSpot {                                      // may have been mid-sale at the shop
            Fishing.fclick("fishingMinigameResultCloseButton", 0.2)       // a catch left up covers the shop too
            Points.click("fishingShopCloseButton", 0.2)
            Points.leaveDialogue(skip: true)
        } else {
            if f.lineOut { _ = f.reelIn(halt) }
            // the catch or Fishing Failed window can show a few seconds late
            let end = mono() + Macro.LATE_RESULT_S
            var seen = false
            while mono() < end && !halt() {
                let st = Fishing.windowState()
                if st == "catch" || st == "failed" { _ = Fishing.closeCatch(halt) }
                if st == "catch" || st == "failed" || st == "fish" { seen = true; break }
                rest(0.2)
            }
            if !seen { Fishing.fclick("fishingMinigameResultCloseButton", 0.2) }     // state not read: close the centred catch window
        }
        f.lineOut = false
    }

    /// "merchant" or "pop" if one is waiting, else "".
    func dropped() -> String { merchantDue != nil ? "merchant" : popDue != nil ? "pop" : "" }

    /// Menu work between fish, never with a line out.
    private func betweenFish(_ halt: () -> Bool, _ tag: String, _ why: String, _ work: () -> Void) {
        if let f = fisher, f.atSpot && f.lineOut {
            if !f.pause {
                f.pause = true
                Log.note(tag, "wait_for_catch task=\"\(why)\"")
            }
            return
        }
        if let f = fisher {
            let left = Fishing.windowState()
            if left == "catch" || left == "failed" {        // a card the last run left covers every menu
                _ = Fishing.closeCatch(halt)
            } else if left == "line" && !f.atSpot {         // its cast too: a bite would open one
                _ = f.reelIn(halt)
            }
        }
        Game.INTERRUPT = { [weak self] in self?.dropped() ?? "" }
        beat = mono()
        let was = prefs.backgroundOn ? onMain { NSWorkspace.shared.frontmostApplication } : nil
        work()
        Game.INTERRUPT = nil
        if Macro.WALKS.contains(tag) { walked(tag) }
        let d = dropped()
        if !d.isEmpty { Log.note(tag, "interrupted next=\(d)") }     // an open Inventory is reused
        if let f = fisher {
            f.pause = false
            f.recast = f.atSpot && !f.lineOut
        }
        if fisher == nil, let was = was { giveBack(was) }           // Background mode: your app back after the burst
    }

    func walked(_ tag: String) {
        movedAt = mono()                                    // off the spawn pad now: the next walk resets first
        if crackOn { (inDimension, edenBack) = (false, "back to Eden's dimension after \(tag)") }     // walks reset to the main world
    }

    /// Put the kept aura back on; backs off when it fails.
    func equipTurn() {
        guard let aura = equipAura else { equipDue = nil; return }
        let tellLog = { (m: String) in Log.note("equip", m) }
        let halt = { [unowned self] in Game.ABORT || self.needRejoin != nil || self.merchantDue != nil || self.popDue != nil }
        let logged = { [unowned self] (since: Double) -> Bool in
            let (name, at) = self.auraLogged                // lines from before this run don't count
            return name != nil && Auras.norm(name) == Auras.norm(aura) && at >= max(since, self.runWall)
        }
        let other = { [unowned self] (since: Double) -> String? in
            let (name, at) = self.auraLogged
            let same = Auras.norm(name) == Auras.norm(aura)
            guard let n = name, n != "_None_", !same, at >= max(since, self.runWall) else { return nil }
            return n
        }
        equipDue = nil
        equipBusyAt = mono()
        let on = Equip.equip(aura, halt, tellLog, logged: logged, other: other)
        equipBusyAt = mono()
        if on {
            equipFails = 0
        } else if !halt() {
            equipFails += 1
            let wait = min(Macro.EQUIP_RETRY_S * pow(2, Double(equipFails - 1)), 3600)     // 5, 10, 20, 40, 60 min
            equipDue = mono() + wait
            tellLog("trying again in \(Int(wait) / 60) minutes")
            if equipFails == 1 { tell("Could not equip \(aura)", "Trying again in \(Int(wait) / 60) minutes", Discord.BAD, "Aura") }
        } else {
            equipDue = mono()                               // check again after
        }
    }

    /// A picked biome started: a Cursed Rune Fragment is due after the set time. Any other cancels it.
    private func runeBiomeChanged(_ name: String) {
        guard let biome = Macro.runeBiome(name, runeBiomes) else {
            runeDue = nil
            return
        }
        runeDue = mono() + runeWait
        runeTries = 0
        Log.note("rune", "\(biome.pretty) started: a Cursed Rune Fragment in \(Int(runeWait)) s")
    }

    private func runeTurn() {
        let tellLog = { (m: String) in Log.note("rune", m) }
        guard let biome = Macro.runeBiome(biomeNow, runeBiomes) else {
            tellLog("the biome is over (\(biomeNow.isEmpty ? "unknown" : biomeNow.pretty) now): no Cursed Rune Fragment used")
            runeDue = nil
            return
        }
        let used = Game.itemPass(say: tellLog, terms: [Macro.RUNE]) ?? []
        if used.isEmpty && !dropped().isEmpty { return }    // still due
        runeTries += 1
        if !used.isEmpty {
            runeDue = nil
            tell("Used a Cursed Rune Fragment", biome.pretty, Discord.GOOD, "Rune")
        } else if runeTries < Macro.RUNE_TRIES {
            runeDue = mono() + Macro.RUNE_RETRY_S
        } else {
            runeDue = nil
            tell("Cursed Rune Fragment not used", "Ensure you have one", Discord.BAD, "Rune")
        }
    }

    /// A picked biome started: pop now. Leaving it cancels a pop that hasn't started.
    private func popBiomeChanged(_ name: String) {
        let biome = Macro.runeBiome(name, popBiomes)
        popDue = biome != nil && (popList[biome!] ?? []).contains { $0.1 > 0 } ? biome : nil
        popLeft = nil
        if let p = popDue {
            Log.note("pop", "\(p.pretty) started: popping \((popList[p] ?? []).map { "\($0.0) x\($0.1)" }.joined(separator: ", "))")
        }
    }

    /// Use each listed potion (or run the obby), in list order, while the biome lasts.
    private func popTurn(_ halt: @escaping () -> Bool) {
        guard let biome = popDue else { return }
        popDue = nil
        var left: [(String, Int)]
        if let l = popLeft, l.0 == biome { left = l.1 } else { left = popList[biome] ?? [] }
        left = left.filter { $0.1 > 0 }                      // 0 = off
        popLeft = nil
        let tellLog = { (m: String) in Log.note("pop", m) }
        let over = { [unowned self] in halt() || Macro.runeBiome(self.biomeNow, [biome]) == nil }   // stops mid-potion too
        var used = [String]()
        var i = 0
        while i < left.count {
            if over() { break }
            let (name, amount) = left[i]
            var n = 0
            if name == Potions.BLESSING {
                closeGuis()                                  // the Inventory may be open from the potion before
                // one go if potions wait below it: the biome could end first
                n = obbyRun(over, tellLog, tries: left.count > 1 ? 1 : Macro.OBBY_TRIES) == .arrived ? amount : 0
                if n > 0 { used.append("Obby blessing walk") }
            } else {
                n = Potions.use(name, amount, over, tellLog)
                if n > 0 { used.append("\(name) x\(n)") }
            }
            let remaining = halt() ? amount - n : 0          // done, or not in the Inventory
            if remaining <= 0 { left.remove(at: i) } else { left[i] = (name, remaining); i += 1 }
        }
        closeGuis()
        if !left.isEmpty && Macro.runeBiome(biomeNow, [biome]) == nil {
            tellLog("\(biome.pretty) is over (\(biomeNow.isEmpty ? "unknown" : biomeNow.pretty) now): stopping")
        } else if !left.isEmpty && halt() && !Game.ABORT && popDue == nil {
            popLeft = (biome, left)                         // a rejoin cut it short: finish once back in
            popDue = biome
            tellLog("interrupted: \(left.map { $0.0 }.joined(separator: ", ")) left for after the rejoin")
        }
        if !used.isEmpty {
            tell("Used potions in \(biome.pretty)", used.joined(separator: ", "), Discord.biomeColour(biome), "Potions")
        } else if !over() {
            tell("No potions used in \(biome.pretty)", "None of the picked items could be used", Discord.BAD, "Potions")
        }
    }

    private func selectorLanded() -> Bool {
        guard let s = selectorBiome else { return false }
        return Discord.baseBiome(biomeNow).replacingOccurrences(of: " ", with: "") == s.replacingOccurrences(of: " ", with: "")
    }

    private func selectorTurn() {
        guard let biome = selectorBiome, let drive = Selector.DRIVES[biome] else { selectorDue = nil; return }
        let tellLog = { (m: String) in Log.note("selector", m) }
        let halt = { [unowned self] in Game.ABORT || self.needRejoin != nil || self.merchantDue != nil || self.popDue != nil
            || self.itemHold() != nil }                     // a held biome started mid-trip
        var (outcome, wait) = Selector.use(biome, halt, tellLog)
        let now = mono()
        selectorRefused = outcome == "refused" ? selectorRefused + 1 : 0
        let missed = outcome == "no selector" || outcome == "no drive"      // a lost key or a cutscene does this too
        selectorMissed = missed ? selectorMissed + 1 : 0
        if missed {                                         // back off, never give up: 5, 10, 20, 40, 60 min
            wait = min(Macro.SELECTOR_RETRY_S * pow(2, Double(selectorMissed - 1)), 3600)
            selectorDue = now + (wait ?? 0)
            let what = outcome == "no selector" ? "No Biome Selector in the inventory"
                : "\(drive) is not in its list (not unlocked yet?)"
            tellLog("\(what) (miss \(selectorMissed)): looking again in \(Int(wait ?? 0) / 60) min")
            if selectorMissed == Macro.SELECTOR_MISSES {
                tell("Could not use the Biome Selector", "\(what). MMacro will keep trying, at least once an hour", Discord.BAD, "Biome Selector")
            }
        } else if selectorRefused >= Macro.SELECTOR_REFUSALS {
            selectorDue = nil
            tell("Biome Selector stopped", "Failed \(Macro.SELECTOR_REFUSALS) times in a row. Check for \(drive) in the inventory", Discord.BAD, "Biome Selector")
        } else if outcome == "used" {
            selectorDue = now + Selector.EVERY_S
            var dues = itemDue                              // the biome it set blocks them a while
            for t in [Game.BR, Game.SC] { dues[t] = max(dues[t] ?? 0, mono() + Macro.SELECTOR_ITEMS_S) }
            itemDue = dues
            tell("Biome Selector used", "\(biome.pretty) (\(drive))", Discord.GOOD, "Biome Selector")
        } else if outcome == "recharging" {
            selectorDue = now + (wait ?? 0) + Macro.ITEM_SPARE_S
            tellLog("selector_recharging retry_s=\(Int((wait ?? 0) + Macro.ITEM_SPARE_S))")
        } else if outcome == "stopped" {
            selectorDue = now
            selectorStray = 3                          // its window may be up still, hidden from the close
        } else if outcome == "refused" {
            selectorDue = now + Macro.SELECTOR_REFUSED_S
        } else if outcome == "unstable" {
            selectorDue = now + Macro.SELECTOR_RETRY_S
        } else {
            selectorDue = nil
            tell("Biome Selector stopped", "Unknown outcome: \(outcome)", Discord.BAD, "Biome Selector")
        }
    }

    /// A used Biome Randomizer starts a biome. If none did, it was a little early: one more go, then the normal wait.
    private func brLanded() {
        guard let used = brUsed, wall() - used.1 >= Macro.BR_CHECK_S else { return }
        brRetry = biomeAt < used.0 && !brRetry                // a biome from an SC in the same visit counts too
        brUsed = nil
        if brRetry {
            itemDue[Game.BR] = mono() + Macro.BR_AGAIN_S
            Log.note("items", "WARN br_no_biome_change again_s=\(Int(Macro.BR_AGAIN_S))")
        }
    }

    /// The biome SC, BR and the Biome Selector wait out: a "Biomes to Skip" one, or one Auto Potions uses potions in.
    private func itemHold() -> String? {
        let lists = popList
        let pops = popBiomes.filter { b in b != "NORMAL" && (lists[b] ?? []).contains { $0.1 > 0 } }
        return Macro.runeBiome(biomeNow, holdBiomes.union(pops))
    }

    /// An item is due and no "Biomes to Skip" biome is on. A due use that a biome holds back posts once.
    private func itemsDue() -> Bool {
        brLanded()
        let now = mono()
        let due = [Game.BR, Game.SC].contains { now >= (itemDue[$0] ?? 0) }
        let held = due ? itemHold() : nil
        if let h = held, !itemsHeld {
            itemsHeld = true                                  // until the next use
            tell("Not using SC or BR for now", "\(h.pretty) is active, so MMacro waits until it ends", Discord.biomeColour(h), "Auto SC + BR")
        }
        return due && held == nil
    }

    /// Use whichever items are due.
    private func spendItems() {
        let tellLog = { (m: String) in Log.note("items", m) }
        let now = mono()
        let due = [Game.BR, Game.SC].filter { now >= (itemDue[$0] ?? 0) }
        if due.isEmpty { return }
        let held = { [unowned self] in self.itemHold() }    // live: a biome can start mid-trip
        let began = wall()                                  // a biome from the BR can start before the pass ends
        guard let got = Game.itemPass(say: tellLog, terms: due, held: held) else {
            var dues = itemDue                              // Inventory never seen (cutscene): nothing was missing
            for t in due { dues[t] = mono() + Macro.ITEM_RETRY_S }
            itemDue = dues
            return
        }
        let done = mono()                                   // the cooldown starts at Use, not when the pass began
        let cut = !dropped().isEmpty ? dropped() : (held() != nil ? "hold" : "")    // held ones stay due till it ends
        let tried = due.filter { got.contains($0) || cut.isEmpty }
        var dues = itemDue
        for t in tried {                                    // one not found again and again: longer waits, up to its cooldown
            let every = Macro.ITEM_EVERY_S[t] ?? 0
            let misses = got.contains(t) ? 0 : (itemMiss[t] ?? 0) + 1
            itemMiss[t] = misses
            dues[t] = done + (misses == 0 ? every + Macro.ITEM_SPARE_S : min(Macro.ITEM_RETRY_S * pow(2, Double(misses - 1)), every))
        }
        itemDue = dues
        if got.contains(Game.BR) { brUsed = (began, wall()) }
        for t in due where !tried.contains(t) { tellLog("item_deferred item=\"\(t)\" until=\(cut)") }
        if tried.isEmpty { return }
        itemsHeld = false
        let missed = tried.filter { !got.contains($0) }.map { $0.pretty }.joined(separator: ", ")
        if !got.isEmpty {
            tell("Used a " + got.map { $0.pretty }.joined(separator: " and a "), missed.isEmpty ? "" : "\(missed) wasn't used",
                 Discord.INFO, "Auto SC + BR")
        } else {
            tell("No SC or BR found in your inventory", missed, Discord.INFO, "Auto SC + BR")
        }
        if !missed.isEmpty { closeGuis() }
    }

    // MARK: stats

    /// Read the fish points, save what's new to the history, and log the totals.
    private func statsTurn(final: Bool = false, read: Bool = true) {
        guard let s = stats else { return }
        let t = mono()
        if let value = idleOnly || !read ? nil : Stats.readPointsSure() {
            let change = s.points(value)
            Log.note("stats", "points_read value=\(value) change=\(change >= 0 ? "+" : "")\(change) "
                     + String(format: "took_s=%.1f", mono() - t))
        } else if read && !idleOnly {
            Log.note("stats", String(format: "WARN points_unread took_s=%.1f", mono() - t))
        }
        s.save(mono())
        if final { s.end = mono() }
        Log.note("stats", "\(final ? "run_stats" : "stats") \(Stats.line(s.summary(mono()))) mem_mb=\(memoryMB())")
        DispatchQueue.main.async { [weak self] in self?.statsTick += 1 }
    }

    // MARK: Stella's cauldron

    /// Watches the bottom-right notifications for crafted potions while a crafting run is going.
    private func watchCrafted() {
        var up = false, heard = false, owed = false
        let run = runWall                                 // a quick Stop and Start: the old one ends
        while running && !closing && run == runWall && (craftStage != nil || !craftList.isEmpty) {
            autoreleasepool {
                if owed && craftStage == "wait" {           // crafted while the Lucky Potions were being bought
                    owed = false
                    Log.note("craft", "crafted_during_buy item=\"Heavenly Potion\" luckies=\(Macro.CRAFT_LUCKIES)")
                    wantLuckies()
                }
                let name = atCauldron ? nil : Crafter.craftedName()
                if name == nil {
                    up = false
                    if !Crafter.lastWords.isEmpty && !heard {
                        Log.note("craft", "DEBUG notification_not_crafted text=\"\(Crafter.lastWords)\"")
                    }
                    heard = !Crafter.lastWords.isEmpty
                } else if !up && mono() - craftPosted > Macro.CRAFT_POSTED_S {
                    up = true
                    let n = name ?? ""
                    let shot = Crafter.toastPNG()
                    Log.note("craft", "crafted_notification item=\"\(n.isEmpty ? "unreadable" : n)\"")
                    let stage = craftStage
                    let heavenly = n == "Heavenly Potion" || n.isEmpty
                    if (heavenly && stage == "wait") || (n == "Heavenly Potion" && stage == "cauldron") {     // its Auto started before a failed visit
                        crafted(shot)
                    } else {
                        owed = owed || (heavenly && stage == "buy")
                        tell("Crafted", n.isEmpty ? "a potion" : n, Discord.GOOD, "Craft", shot: shot)
                        if !craftList.isEmpty && stage == nil { craftAgainFor(n, "crafted_notification") }
                    }
                }
            }
            rest(0.5)
        }
    }

    /// After `name` was crafted: visit again now (one item: its Auto keeps going; several: if asked to re-add).
    private func craftAgainFor(_ name: String, _ why: String) {
        if craftList.count == 1 {
            craftDue = mono()
            Log.note("craft", "craft_revisit item=\"\(craftList[0])\" reason=\(why)")
            return
        }
        if !craftReadd { return }
        guard let item = craftList.first(where: { !name.isEmpty && ($0 == name || Crafter.base($0) == name) }) else {
            Log.note("craft", "WARN craft_revisit_skipped crafted=\"\(name.isEmpty ? "unreadable" : name)\" reason=not_in_list")
            return
        }
        craftAgain = item
        Log.note("craft", "craft_revisit item=\"\(item)\" reason=\(why)")
    }

    /// A Heavenly Potion came out: post it and buy the next batch of Lucky Potions.
    private func crafted(_ shot: Data? = nil) {
        Log.note("craft", "craft_done item=\"Heavenly Potion\" luckies=\(Macro.CRAFT_LUCKIES) "
                 + "sell_window_s=\(Int(Macro.CRAFT_SELL_SOON_S))")
        tell("Heavenly Potion crafted", "", Discord.GOOD, "Craft", shot: shot)
        craftPosted = mono()
        wantLuckies()
    }

    /// Lucky Potions on the next Flarg visit, or a trip of their own after CRAFT_SELL_SOON_S.
    private func wantLuckies() {
        if !craftBuy {                                  // buying off: the cauldron uses the bag's Lucky Potions
            Log.note("craft", "lucky_buy_skipped reason=\"Buy Lucky Potions off\"")
            craftStage = "wait"
            return
        }
        if let f = fisher {
            f.bought = nil
            f.toBuy = ("Lucky Potion", Macro.CRAFT_LUCKIES)
        }
        craftStage = "buy"
        craftAt = mono() + Macro.CRAFT_SELL_SOON_S
    }

    private func luckyTurn(_ halt: () -> Bool) {
        guard let f = fisher else { return }
        f.bought = nil
        Log.note("craft", "lucky_buy n=\(Macro.CRAFT_LUCKIES) sell=false")
        f.buyTrip(halt, item: "Lucky Potion", amount: Macro.CRAFT_LUCKIES)
        luckyDone(halt)
    }

    /// After a buy: wait for the craft, or try again later (longer each time it's short of points).
    private func luckyDone(_ halt: () -> Bool) {
        guard let f = fisher else { return }
        if let got = f.bought, let n = got, n > 0 {
            Log.note("craft", "lucky_bought n=\(n)")
            craftStage = "wait"
            craftShort = 0
            f.bought = nil
        } else if !halt() {
            let short = f.bought.map { $0 != nil } ?? false       // the shop answered: 0 means points or stock ran out
            craftShort = short ? craftShort + 1 : 0
            let wait = Macro.CRAFT_RETRY_S * Double(min(1 << max(0, craftShort - 1), 6))
            Log.note("craft", "WARN lucky_buy_failed reason=\"\(short ? "not enough fish points or sold out" : "the shop did not answer")\" "
                     + "attempt=\(craftShort) retry_s=\(Int(wait))")
            craftAt = mono() + wait
            f.bought = nil
            f.toBuy = nil
        }
    }

    /// Reset, square the camera and walk to the cauldron; true once its screen is open.
    func toCauldron(_ halt: () -> Bool) -> Bool {
        var route = fishVip ? Crafter.ROUTE : Crafter.ROUTE_FREE
        if fishVip && wearsAbyssal() {
            if abyssalUp(halt) { route = Crafter.ROUTE_ABYSSAL }
        } else if !fishVip {
            keptOff(halt)
        }
        for go in 1...2 {
            var why: String
            if !Fishing.respawn(halt) {
                why = "the reset did not go through"
            } else if !Game.alignCamera(halt) {
                why = "the camera could not be set"
            } else if !Fishing.walk(route, halt) {
                return false
            } else if Crafter.openCauldron(halt) {
                return true
            } else {
                why = "E at the end of the walk opened nothing (the walk went off course)"
                Points.leaveDialogue(skip: true)
            }
            if halt() { return false }
            Log.note("craft", "WARN cauldron_walk_failed attempt=\(go)/2 reason=\"\(why)\"")
        }
        return false
    }

    /// One visit to Stella's cauldron: Auto Heavenly Potion, a re-add, or Auto craft's next item.
    private func cauldronTurn(_ halt: () -> Bool) {
        let say = { (m: String) in Log.note("craft", m) }
        let hp = craftStage == "cauldron"
        fisher?.lost()
        atCauldron = true
        defer {
            Crafter.close { Game.ABORT || self.needRejoin != nil }
            Points.leaveDialogue(skip: true)
            atCauldron = false
            abyssalOff(halt)
            if halt() {
                let later = mono() + Macro.CRAFT_RETRY_S
                if let d = craftDue { craftDue = max(d, later) }
                if craftStage == "cauldron" { craftAt = max(craftAt, later) }
            }
        }
        if !toCauldron(halt) {
            if !halt() {
                say("WARN cauldron_closed retry_s=\(Int(Macro.CRAFT_RETRY_S))")
                craftAt = mono() + Macro.CRAFT_RETRY_S
                if craftDue != nil { craftDue = mono() + Macro.CRAFT_RETRY_S }
            }
            return
        }
        if hp {
            let got = Crafter.autoStart(halt, "Heavenly Potion", say)
            say("craft_result item=\"Heavenly Potion\" result=\(got ?? "false")")
            if got == "crafted" {
                crafted(Crafter.lastShot)
            } else if got == "added" {
                say("craft_pending item=\"Heavenly Potion\" luckies=\(Macro.CRAFT_LUCKIES)")
                wantLuckies()
            } else if !halt() {
                craftAt = mono() + Macro.CRAFT_RETRY_S
            }
        }
        let again = craftAgain
        craftAgain = nil
        if let item = again {
            readdHere(halt, item, say)
        } else if !craftList.isEmpty, let due = craftDue, mono() >= due {
            let name = craftList[craftTurn % craftList.count]
            let got = Crafter.autoStart(halt, name, say)
            say("craft_result item=\"\(name)\" result=\(got ?? "false") next_min=\(craftEveryMin)")
            if got == "crafted" {
                tell("Crafted", name, Discord.GOOD, "Craft", shot: Crafter.lastShot)
                craftPosted = mono()
            }
            if got != nil { craftTurn += 1 }
            if got != nil && craftList.count == 1 && craftStage == nil {
                craftDue = nil                                  // its Auto keeps going: back when it's crafted
                say("craft_wait item=\"\(name)\" until=crafted_notification")
            } else if got != nil || !halt() {
                craftDue = mono() + Double(craftEveryMin) * 60
            }
            if got == "crafted" && craftStage == nil && (craftList.count == 1 || craftReadd) {
                readdHere(halt, name, say)                      // standing here: not a walk straight back
            }
            if craftStage != nil && name != "Heavenly Potion" && !halt() {
                Crafter.autoBack(halt, "Heavenly Potion", say)  // one recipe's Auto at a time
            }
        }
    }

    // MARK: Quest Board

    /// Quest state is set once per launch, so a Stop and Start doesn't forget tried deliveries or a waiting Resonance.
    private func questStart() {
        if !questFresh { return }
        questFresh = false
        questDue = nil
        questWasOn = false
        questTried = [:]
        questLookBoard = false
        grailWait = nil
        boardAt = 0
    }

    /// Seconds the visit cap still holds the board back (0 = go), unless a quest is ready or waits for this biome.
    private func boardWait() -> Double {
        let (on, minutes) = ui { ($0.questCapOn, $0.questCapMinutes) }
        if !on || questLookBoard || QuestBoard.waitsFor(biomeNow) { return 0 }
        return max(0, boardAt + Double(minutes) * 60 - mono())
    }

    /// Joined and nothing walked since (Start counts as a walk): still on the spawn pad, so no reset first.
    private func atSpawn() -> Bool { spawnAt > movedAt && !(fisher?.atSpot ?? false) }

    /// Nothing but Anti-AFK on (and no clip key): Idle, which never clicks in Roblox.
    private func idleNow() -> Bool {
        !Macro.IDLE_OFF.contains { prefs[keyPath: $0] } && !(prefs.clipOn && prefs.clipKeyOn)
    }

    /// A picked biome on: reset to the main world; the run loop cracks back once it changes.
    private func edenBiomeTurn(_ halt: () -> Bool) {
        if let a = Macro.runeBiome(biomeNow, edenLeave), inDimension {
            Log.note("eden", "eden_leave biome=\"\(a.pretty)\" action=reset")
            if Fishing.respawn(halt) { (inDimension, edenBack) = (false, "the biome changed") }
        }
    }

    /// Walk to the Quest Board: claim, take, dismiss, then do the open quests it can. Back in an hour while a slot
    /// is free, else when the Quests dot shows.
    private func questTurn(_ busy: @escaping () -> Bool) {
        let say = { (m: String) in Log.note("quest", m) }
        fisher?.lost()
        var picked = ui { $0.questKinds }
        if merchantDetect { picked.formUnion(["mari", "jester"]) }        // the merchant visit's talk does these
        let (vip, dismiss, aura) = ui { ($0.fishVip, $0.questDismiss, $0.huntAura.trimmed) }
        let fresh = atSpawn()                           // just joined: already where the walk starts
        boardAt = mono()
        let look = questLookBoard
        questLookBoard = false
        let (skipText, breaks) = ui { ($0.questSkip, QuestBoard.BREAK_BIOMES.filter($0.questBreakBiomes.contains)) }
        let skip = QuestBoard.skipList(skipText)
        let drop = questTried.filter { $0.value >= 2 }.map { $0.key }
        let (got, open) = keptAside(busy) {
            QuestBoard.visit(busy, picked: picked, vip: vip, say, drop: drop, look: look, dismiss: dismiss, skip: skip,
                             biomes: breaks, fresh: fresh)
        }
        let boardShot = QuestBoard.lastShot, done = QuestBoard.lastDone
        questTried = questTried.filter { t, _ in got == nil || open.contains { QuestBoard.same(t, $0.0) } }
        for (title, task) in open {
            if busy() { break }
            let k = QuestBoard.kind(title, task)
            let key = questTried.keys.first { QuestBoard.same($0, title) } ?? title
            if QuestBoard.listed(title, task, skip) {
                if questTried[key] != 2 { questDue = mono() + Macro.QUEST_SOON_S }     // back soon to dismiss it
                questTried[key] = 2                     // on the dismiss list: never done, dismissed next visit
                continue
            }
            let n = questTried[key]
            if k == "delivery" && picked.contains("delivery") && n != 0 && (n ?? 0) < 2 {
                let who = QuestBoard.npc(task) ?? ""
                if vip && wearsAbyssal() && !keptAbyssal() && (who == "Lime" || who == "Jake") {     // Stella's keeps the current aura
                    abyssalUp(busy)
                }
                let sent = keptAside(busy) { QuestBoard.deliver(who, busy, vip: vip, say, abyssal: abyssalOn) }
                abyssalOff(busy)
                if let how = sent {
                    // 0 = may have worked: never walked again or dismissed; 2 failed tries = dismissed next visit
                    questTried[key] = how == "failed" ? (n ?? 0) + 1 : 0
                    questDue = mono() + Macro.QUEST_SOON_S
                    questLookBoard = true
                }
            } else if k == "resonance" && picked.contains("resonance") && QuestBoard.resWanted(title, task) {
                let biome = Grail.biomeFor(title, task)
                if QuestBoard.wasOffered(biome) {
                    say("resonance_offered biome=\(biome ?? "") title=\"\(title)\" then=claim")
                } else if Grail.biomeIs(biomeNow.isEmpty ? Grail.currentBiome() : biomeNow, biome) {
                    grailWait = nil
                    let on = { [unowned self] in Grail.biomeIs(self.biomeNow, biome) }   // never up there once it's over
                    if keptAside(busy, { Grail.offer({ busy() || !on() }, say, item: Grail.itemFor(task) ?? "", vip: vip) }) {
                        questDue = mono() + Macro.QUEST_SOON_S
                        let b = Chalice.key(biome)
                        if !b.isEmpty { chaliceDone(b) }                // the same offer is the Chalice boost
                    } else {
                        grailWait = biome                               // again while it lasts, or the next one
                        if !on() { say("resonance_dropped biome=\(biome ?? "") now=\"\(biomeNow.pretty)\"") }
                    }
                } else {
                    if biome != nil { grailWait = biome }               // the main loop calls us back when it starts
                    say("resonance_waits biome=\(biome ?? "None") title=\"\(title)\" task=\"\(task)\"")
                }
            } else if k == "player" && picked.contains("player") && mono() < huntRest {
                say("hunt_rests left_s=\(Int(huntRest - mono()))")
            } else if k == "player" && picked.contains("player") {
                fisher?.lost()
                hunting = true                                          // its server switches are not drops
                let why = QuestBoard.huntPlayers({ [unowned self] in self.beat = mono(); return Game.ABORT },
                                                 aura: aura, privateLink: serverLink, say, browser: browserRejoin,
                                                 news: { [weak self] t, d in self?.tell(t, d, Discord.INFO, "Quest Board") })
                hunting = false
                huntEnd = mono()
                watch?.dropped = nil
                if !QuestBoard.lastHunt.back && !Game.ABORT {
                    needRejoin = Macro.STILL_PUBLIC + " after the Player Hunt"     // retried till home
                }
                if equipAura != nil { equipDue = mono() }               // the kept aura straight back on
                questLookBoard = why != "stopped"                       // the menu can miss a finished quest
                if why == "timeout" || why == "join_failed" { huntRest = mono() + Macro.HUNT_REST_S }   // gave up means gave up
                let (t, d, c): (String, String, Int) = [
                    "done": ("Player Hunt finished", "All kills done", Discord.GOOD),
                    "dot": ("Player Hunt paused", "A quest finished, checking the Quest Board", Discord.INFO),
                    "timeout": ("Player Hunt gave up", "Not finished after \(Int(QuestBoard.HUNT_MIN)) minutes, next try in "
                                + "\(Int(Macro.HUNT_REST_S) / 60) minutes", Discord.BAD),
                    "join_failed": ("Player Hunt stopped", "Could not join a public server", Discord.BAD),
                ][why] ?? ("Player Hunt stopped", "MMacro was stopped", Discord.INFO)
                tell(t, d + QuestBoard.kills(QuestBoard.lastHunt.progress) + "\nPublic servers tried: \(QuestBoard.lastHunt.servers)",
                     c, "Quest Board", shot: QuestBoard.lastShot)
                questDue = mono() + Macro.QUEST_SOON_S
            }
        }
        guard let (claimed, accepted, dismissed, active) = got else {
            questDue = mono() + (busy() && !Game.ABORT ? 0 : Macro.QUEST_RETRY_S)
            say("WARN quest_board_not_opened retry_s=\(Int(Macro.QUEST_RETRY_S))")
            return
        }
        if questDue.map({ $0 <= mono() }) ?? true {
            questDue = active < QuestBoard.MAX_ACTIVE ? mono() + Macro.QUEST_EVERY_S : nil
        }
        say("quest_done claimed=\(claimed) accepted=\(accepted) dismissed=\(dismissed) active=\(active)")
        if claimed + accepted + dismissed > 0 {
            var lines = [String]()
            for (what, n, k) in [("Claimed", claimed, "claim"), ("Took", accepted, "accept"), ("Dismissed", dismissed, "dismiss")] where n > 0 {
                let names = (done[k] ?? []).joined(separator: ", ")
                lines.append("\(what) \(n): \(names.isEmpty ? "-" : names)")
            }
            lines.append("\(active) of \(QuestBoard.MAX_ACTIVE) quests active")
            tell(claimed > 0 ? "Quests claimed" : accepted > 0 ? "Quests taken" : "Quests dismissed", lines.joined(separator: "\n"),
                 claimed + accepted > 0 ? Discord.GOOD : Discord.INFO, "Quest Board", shot: claimed > 0 ? boardShot : nil)
        }
    }

    // MARK: Chalice

    /// The biome on now if it still needs its Grail offer, else "".
    func chaliceWanted() -> String {
        let b = Chalice.key(biomeNow)
        if !chalice.due(b, chalicePicked) || mono() < chaliceAt { return "" }
        let k = "\(b)|\(biomeAt)", late = biomeAt > 0 ? wall() - biomeAt : 0
        if Macro.CHALICE_SHORT.contains(b) && late > Macro.CHALICE_LATE_S && (chaliceTries[k] ?? 0) < Macro.CHALICE_TRIPS {
            chaliceTries[k] = Macro.CHALICE_TRIPS
            Log.note("chalice", "chalice_too_late biome=\"\(b.pretty)\" since_s=\(Int(late))")
        }
        return (chaliceTries[k] ?? 0) < Macro.CHALICE_TRIPS ? b : ""
    }

    /// To the Grail with the biome's item; a missed offer goes again while the biome lasts.
    private func chaliceTurn(_ busy: @escaping () -> Bool) {
        let say = { (m: String) in Log.note("chalice", m) }
        let b = chaliceWanted()
        if b.isEmpty { return }
        fisher?.lost()
        let item = Chalice.BOOST[b]?.0 ?? ""
        let on = { [unowned self] in Chalice.key(self.biomeNow) == b }
        say("chalice_trip biome=\"\(b.pretty)\" item=\"\(item)\"")
        let got = keptAside(busy) { Grail.offer({ busy() || !on() }, say, item: Grail.squash(item), vip: fishVip) }
        if got {
            chaliceDone(b)
        } else if !on() {                                // the biome ended on the way: no offer, no retry
            say("chalice_dropped biome=\"\(b.pretty)\" now=\"\(biomeNow.pretty)\"")
        } else if !busy() {                              // cut short by a merchant or a rejoin: not counted
            let k = "\(b)|\(biomeAt)"
            chaliceTries[k, default: 0] += 1
            chaliceAt = mono() + Macro.CHALICE_RETRY_S
            say("WARN chalice_missed biome=\"\(b.pretty)\" trip=\(chaliceTries[k]!)/\(Macro.CHALICE_TRIPS)")
        }
    }

    /// An offer went in: the biome joins the boost, the hour starts again, a Resonance quest needs no walk.
    func chaliceDone(_ b: String) {
        chalice.offered(b)
        QuestBoard.offered(b)
        Settings.save(chalice.saved)
        let names = chalice.active.map { $0.pretty }.joined(separator: ", ")
        let luck = Chalice.BOOST[b]?.1 ?? 0
        Log.note("chalice", "chalice_boost biome=\"\(b.pretty)\" luck=\(luck) active=\"\(names)\"")
        if let w = grailWait, Grail.biomeIs(b, w) {
            grailWait = nil
            questDue = mono()                            // done: the board claims it
        }
        tell("Chalice boost: \(b.pretty) (+\(Chalice.pct(luck)) luck)",
             "Active: \(names)\nTotal: +\(Chalice.pct(chalice.luck())) luck, +\(Chalice.pct(chalice.speed())) roll speed\nTime left: 60 min",
             Discord.GOOD, "Chalice")
        DispatchQueue.main.async { [weak self] in self?.statsTick += 1 }
    }

    /// Add everything for `name` on this cauldron visit; crafted again on the spot = posted and added again (3 at most).
    private func readdHere(_ halt: () -> Bool, _ name: String, _ say: (String) -> Void) {
        for _ in 0..<3 {
            if halt() { return }
            let got = Crafter.autoStart(halt, name, say)
            say("craft_result item=\"\(name)\" result=\(got ?? "false") reason=add_all_after_crafted")
            if got != "crafted" { return }
            tell("Crafted", name, Discord.GOOD, "Craft", shot: Crafter.lastShot)
            craftPosted = mono()
        }
    }

    // MARK: Discord test

    /// Post a test to the webhook and say what Discord answered.
    func sendTest() {
        let u = Discord.cleanURL(prefs.webhook)
        if !u.hasPrefix("https://") {
            notice("Add a Discord webhook first, on the Discord page", Theme.bad, ms: 4000)
            return
        }
        notice("Sending a test...", Theme.dim, ms: 2000)
        Discord.event(u, "Test from MMacro", "Webhook works", Discord.GOOD,
                      onError: { [weak self] m in self?.notice(m, Theme.bad, ms: 6000) },
                      onOK: { [weak self] in self?.notice("Test sent to Discord", Theme.good, ms: 3000) })
    }

    // MARK: Memory Match

    private func memoryTurn(_ busy: @escaping () -> Bool, _ halt: @escaping () -> Bool) {
        let say = { (m: String) in Log.note("memory", m) }
        fisher?.lost()
        var route = fishVip ? Crafter.MEMORY : Crafter.MEMORY_FREE
        if keptAbyssal() { route = Crafter.slow(route, 2.0 / 3) }
        let skip = Array(ui { $0.memorySkip })
        var got = MemoryMatch.Outcome.failed("the walk was cut short")
        let fresh = atSpawn()                           // just joined: already where the walk starts
        if fresh { say("memory_walk reset=skipped why=just_joined") }
        if (fresh || Fishing.respawn(busy)) && Game.alignCamera(busy) && Fishing.walk(route, busy) {
            got = MemoryMatch.play(halt, say, skip: skip)
        }
        switch got {
        case .played(let pairs):
            memoryFails = 0
            memoryNext(Macro.MEMORY_EVERY_S, keep: true)
            let why = MemoryMatch.lastWhy, skipped = MemoryMatch.lastSkipped, won = MemoryMatch.lastWon
            say("memory_done pairs=\(pairs)/10 reason=\(why.isEmpty ? "unknown" : why) skipped_cards=\(skipped)")
            let ended = ["all": "every pair was found", "halt": "MMacro was stopped", "time": "it took too long",
                         "chances": "there were no chances left", "turns": "it ran out of turns",
                         "turn_failed": "a card could not be read"][why]
            tell("Memory Match finished", "\(pairs) of 10 pairs" + (ended.map { ", stopped because " + $0 } ?? "")
                 + (skipped > 0 ? "\nSkipped: \(skipped) cards" : "") + (won.isEmpty ? "" : "\nWon: " + won.joined(separator: ", ")),
                 pairs == 10 ? Discord.GOOD : Discord.INFO, "Memory Match",
                 shot: MemoryMatch.lastShot)
        case .wait(let left):
            memoryFails = 0
            if let l = left {
                memoryNext(Double(l) + 60, keep: true)
            } else {
                memoryNext(Macro.MEMORY_RETRY_S)
            }
            say("memory_not_ready retry_s=\(left.map { "\($0)" } ?? "unread")")
        case .failed(let why):
            if busy() {
                memoryDue = mono()
            } else {
                memoryFails += 1
                let wait = Macro.MEMORY_RETRY_S * Double(min(1 << (memoryFails - 1), 8))
                memoryNext(wait)
                say("WARN memory_failed reason=\"\(why)\" attempt=\(memoryFails) retry_s=\(Int(wait))")
            }
        }
    }

    /// Next Memory Match in `s` seconds; `keep` saves it so a restart knows.
    private func memoryNext(_ s: Double, keep: Bool = false) {
        memoryDue = mono() + s
        if keep { Settings.save(["memory_at": Int(wall() + s)]) }
    }

    /// Shut a Biome Selector window left up by a cut-short use; it covers the Inventory.
    private func shutSelector() {
        if selectorStray > 0 { selectorStray = Selector.shut() ? 0 : selectorStray - 1 }
    }

    /// Shut any window, talk or Daily Rewards left open over what fishing, selling and items press
    /// (an Inventory hidden by a cutscene comes back after).
    private func closeStrays() {
        if idleOnly { return }
        shutSelector()
        if Points.dialogueUp() {
            Log.note("menus", "stray_closed window=talk")
            Points.leaveDialogue(skip: true)
        }
        if Points.skipTalk({ Log.note("menus", $0) }) { Log.note("menus", "stray_closed window=talk_box") }
        if Game.shutDaily() { Log.note("menus", "stray_closed window=daily_rewards") }
        if MemoryMatch.shutBoard() { Log.note("menus", "stray_closed window=memory_match") }
        if !Game.inventoryOpen() { return }
        Log.note("menus", "stray_closed window=inventory")
        closeGuis()
        if let f = fisher {
            f.lineOut = false
            f.recast = f.atSpot
        }
    }

    func closeGuis() {
        if fisher != nil, ["catch", "failed"].contains(Fishing.windowState() ?? "") {
            _ = Fishing.closeCatch { Game.ABORT }          // it sits over the Inventory
        }
        Game.closeGuis()
    }
}
