import AppKit
import Combine

/// Your own Discord bot: run and watch MMacro from Discord, for its owners only (discord_bot.py).
/// Talks to Discord's Gateway and REST API directly, so nothing else has to be installed.
final class DiscordBot: ObservableObject {
    static let shared = DiscordBot()

    static let API = "https://discord.com/api/v10"
    static let FEATURES: [(String, String)] = [
        ("fish_on", "Auto Fishing"), ("auto_items", "Auto SC + BR"), ("merchant_on", "Merchant Detection"),
        ("collect_on", "Auto Merchant Buying"), ("eden_on", "Eden Detector"), ("pop_on", "Auto Potions"),
        ("bless_on", "Auto Obby Blessing"), ("dailyq_on", "Auto Daily Quests"), ("fischl_on", "Auto Fischl Shop"),
        ("selector_on", "Auto Biome Selector"), ("craft_on", "Auto Craft"), ("craft_hp", "Auto Heavenly Potion"),
        ("quest_on", "Auto Quest Board"), ("memory_on", "Auto Memory Match"), ("chalice_on", "Auto Chalice"),
        ("equip_on", "Auto Equip Aura"), ("clip_on", "Clip Rare Auras"), ("auto_reconnect", "Auto Reconnect"),
        ("anti_afk", "Anti-AFK"),
    ]
    static let HELP: [(String, String)] = [
        ("Run", "`/start` `/stop` `/restart`\n`/status` shows if MMacro is running, the biome and the run time\n"
            + "`/pause 30` stops for 30 minutes, then starts again. Use `close_roblox` to close Roblox for that time too\n"
            + "`/resume` starts again now"),
        ("Watch", "`/screenshot` a picture of Roblox\n`/live` a picture that keeps updating. `seconds` sets how often\n"
            + "`/stats` `/biomes` what MMacro did and found\n`/logs` the log file"),
        ("Alerts", "`/alerts` send alerts to your DMs, this channel or nowhere\n`/summary 60` a summary every 60 minutes\n"
            + "`/stuck 10` pings you if Roblox is frozen for 10 minutes"),
        ("Settings", "`/features` turn features on and off with buttons\n`/setting` change any setting\n`/profile` load a profile"),
        ("More", "`/rejoin` rejoin the private server\n`/close` close MMacro\n`/pc` shut down or restart the Mac"),
    ]
    static let RETRY_S = 60.0
    static let LIVE_S = 5.0, LIVE_SLOW_S = 60.0       // live view: a new picture this often, slower while Discord won't answer
    static let TOKEN_S = 14.0 * 60                    // where the bot can't post: Discord lets it edit its answer for 15 minutes
    static let REFUSE_S = 1.5                         // a refused Start says so by then
    static let TICK_S = 30.0, LOOK_S = 60.0           // pause end and stuck checks; a picture this often while running
    static let SAME = 1.0                             // pictures closer than this (0-255 grey levels) look the same

    enum State { case off, wait, ok, bad }
    @Published private(set) var state = State.off
    @Published private(set) var text = "Off"
    /// Wall clock a Discord pause ends, 0 = none.
    @Locked var pausedUntil = 0.0

    private weak var macro: Macro?
    private var bag = Set<AnyCancellable>()
    private var job: Task<Void, Never>?
    private var live: Task<Void, Never>?
    @Locked private var token = ""
    @Locked private var owners = [String]()
    @Locked private var appID = ""
    @Locked private var dm = [String: String]()       // user id -> DM channel id

    typealias JSON = [String: Any]

    private struct Say: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }
    private struct HTTPFail: Error { let code: Int }

    // MARK: on and off

    func attach(_ macro: Macro) {
        self.macro = macro
        let p = macro.prefs
        Publishers.CombineLatest3(p.$botOn, p.$botToken, p.$botOwner)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] on, token, owner in self?.restart(on, token.trimmed, owner.trimmed) }
            .store(in: &bag)
    }

    func stop() {
        live?.cancel()
        job?.cancel()
        job = nil
        Discord.bot = nil
    }

    private func show(_ s: State, _ t: String) {
        DispatchQueue.main.async { (self.state, self.text) = (s, t) }
    }

    private func restart(_ on: Bool, _ token: String, _ owner: String) {
        stop()
        if !on { return show(.off, "Off") }
        if token.isEmpty { return show(.bad, "Paste your bot token first") }
        let ids = owner.isEmpty ? [] : owner.components(separatedBy: ",").map { $0.trimmed }
        if !ids.allSatisfy({ $0.isDecimalNumber }) {              // never fall back to the bot's owner on a typo
            return show(.bad, "Discord user IDs are only numbers, with commas between them")
        }
        self.token = token
        owners = ids
        dm = [:]
        show(.wait, "Connecting")
        Discord.bot = { [weak self] a in self?.alert(a) }
        job = Task.detached { [weak self] in await self?.main() }
    }

    /// Tries again while Discord can't be reached (no internet yet, Discord down).
    private func main() async {
        let ticker = Task.detached { [weak self] in await self?.tick() }
        defer { ticker.cancel() }
        var wait = 5.0
        while !Task.isCancelled {
            do {
                let me = try await call("GET", "/oauth2/applications/@me")
                appID = me["id"] as? String ?? ""
                if owners.isEmpty {
                    let team = me["team"] as? JSON, owner = me["owner"] as? JSON
                    owners = [(team?["owner_user_id"] as? String) ?? (owner?["id"] as? String) ?? ""].filter { !$0.isEmpty }
                }
                try await put("/applications/\(appID)/commands", commands())
                wait = 5
                try await gateway()
            } catch is CancellationError {
                return
            } catch let e as HTTPFail where e.code == 401 {
                return show(.bad, "Discord did not accept the token. Copy it again from the Developer Portal")
            } catch {
                if Task.isCancelled { return }
                show(.bad, "Could not reach Discord. Trying again soon")
                Log.note("bot", "WARN bot_offline type=\(type(of: error))")
            }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            wait = min(DiscordBot.RETRY_S, wait * 2)
        }
    }

    // MARK: REST

    /// One call to Discord's API. Waits out a rate limit; throws HTTPFail on an error.
    @discardableResult
    private func call(_ method: String, _ path: String, _ body: Any? = nil, file: (String, Data)? = nil, auth: Bool = true) async throws -> JSON {
        for go in 0..<4 {
            var req = URLRequest(url: URL(string: DiscordBot.API + path)!, timeoutInterval: 30)
            req.httpMethod = method
            req.setValue("DiscordBot (https://github.com/ManasAarohi1/MMacro, \(Macro.VERSION))", forHTTPHeaderField: "User-Agent")
            if auth { req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization") }
            if let b = body {
                let json = try JSONSerialization.data(withJSONObject: b)
                if let (name, data) = file {
                    let mark = "mm" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
                    var all = Data("--\(mark)\r\nContent-Disposition: form-data; name=\"payload_json\"\r\nContent-Type: application/json\r\n\r\n".utf8)
                    all.append(json)
                    all.append(Data("\r\n--\(mark)\r\nContent-Disposition: form-data; name=\"files[0]\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
                    all.append(data)
                    all.append(Data("\r\n--\(mark)--\r\n".utf8))
                    req.setValue("multipart/form-data; boundary=\(mark)", forHTTPHeaderField: "Content-Type")
                    req.httpBody = all
                } else {
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = json
                }
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let got = (try? JSONSerialization.jsonObject(with: data)) as? JSON ?? [:]
            if code == 429 && go < 3 {
                let s = (got["retry_after"] as? NSNumber)?.doubleValue ?? 1
                try await Task.sleep(nanoseconds: UInt64(min(60, max(0.5, s)) * 1e9))
                continue
            }
            if code >= 400 { throw HTTPFail(code: code) }
            return got
        }
        throw HTTPFail(code: 429)
    }

    private func put(_ path: String, _ list: [JSON]) async throws { try await call("PUT", path, list) }

    // MARK: Gateway

    /// One Gateway connection, until it drops. Throws so main() connects again.
    private func gateway() async throws {
        let ws = URLSession.shared.webSocketTask(with: URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!)
        ws.maximumMessageSize = 16 << 20
        ws.resume()
        var beat: Task<Void, Never>?
        let seq = Locked<Int?>(wrappedValue: nil), acked = Locked<Bool>(wrappedValue: true)
        defer {
            beat?.cancel()
            ws.cancel(with: .goingAway, reason: nil)
        }
        func send(_ op: Int, _ d: Any) async throws {
            let data = try JSONSerialization.data(withJSONObject: ["op": op, "d": d])
            try await ws.send(.string(String(decoding: data, as: UTF8.self)))
        }
        while true {
            try Task.checkCancellation()
            let msg = try await withTaskCancellationHandler { try await ws.receive() } onCancel: { ws.cancel() }
            let raw: Data
            switch msg {
            case .string(let s): raw = Data(s.utf8)
            case .data(let d): raw = d
            @unknown default: continue
            }
            guard let m = (try? JSONSerialization.jsonObject(with: raw)) as? JSON else { continue }
            if let s = (m["s"] as? NSNumber)?.intValue { seq.wrappedValue = s }
            switch (m["op"] as? NSNumber)?.intValue {
            case 10:                                              // hello: beat, then say who we are
                let every = ((m["d"] as? JSON)?["heartbeat_interval"] as? NSNumber)?.doubleValue ?? 41250
                beat = Task.detached {
                    try? await Task.sleep(nanoseconds: UInt64(every * Double.random(in: 0.1...0.9) * 1e6))
                    while !Task.isCancelled {
                        if !acked.wrappedValue { ws.cancel(); return }         // a dead connection: main() opens a new one
                        acked.wrappedValue = false
                        let d: Any = seq.wrappedValue.map { $0 as Any } ?? NSNull()
                        if let data = try? JSONSerialization.data(withJSONObject: ["op": 1, "d": d]) {
                            try? await ws.send(.string(String(decoding: data, as: UTF8.self)))
                        }
                        try? await Task.sleep(nanoseconds: UInt64(every * 1e6))
                    }
                }
                try await send(2, ["token": token, "intents": 0, "properties": ["os": "macos", "browser": "MMacro", "device": "MMacro"]])
            case 11: acked.wrappedValue = true
            case 1: try await send(1, seq.wrappedValue.map { $0 as Any } ?? NSNull())
            case 7, 9: return                                     // Discord wants a new connection
            case 0:
                let d = m["d"] as? JSON ?? [:]
                switch m["t"] as? String {
                case "READY":
                    let user = (d["user"] as? JSON)?["username"] as? String ?? "your bot"
                    show(.ok, "Online as \(user)")
                    Log.note("bot", "bot_online user=\"\(user)\"")
                case "INTERACTION_CREATE":
                    Task.detached { [weak self] in await self?.interaction(d) }
                default: break
                }
            default: break
            }
        }
    }

    // MARK: messages

    private func embed(_ title: String, _ text: String = "", _ colour: Int = Discord.INFO, fields: [(String, String, Bool)] = [],
                       image: String? = nil) -> JSON {
        var e: JSON = ["title": title.prefixed(256), "color": colour, "footer": ["text": "MMacro \(Macro.VERSION)"]]
        if !text.isEmpty { e["description"] = text.prefixed(4000) }
        if !fields.isEmpty {
            e["fields"] = fields.prefix(25).map { ["name": $0.0.prefixed(256), "value": $0.1.isEmpty ? "-" : $0.1.prefixed(1024), "inline": $0.2] as JSON }
        }
        if let i = image { e["image"] = ["url": "attachment://\(i)"] }
        return e
    }

    private func body(_ e: JSON?, _ rows: [JSON]? = nil, file: String? = nil) -> JSON {
        var b: JSON = ["embeds": e.map { [$0] } ?? []]
        if let r = rows { b["components"] = r }
        b["attachments"] = file.map { [["id": 0, "filename": $0]] } ?? []
        return b
    }

    private func button(_ label: String, _ id: String, _ style: Int) -> JSON { ["type": 2, "label": label, "style": style, "custom_id": id] }

    private func grid(_ buttons: [JSON]) -> [JSON] {
        stride(from: 0, to: buttons.count, by: 5).map { ["type": 1, "components": Array(buttons[$0..<min($0 + 5, buttons.count)])] }
    }

    private var panel: [JSON] {
        grid([button("Start", "mm:start", 3), button("Stop", "mm:stop", 4), button("Screenshot", "mm:shot", 2),
              button("Refresh", "mm:refresh", 2), button("Rejoin", "mm:rejoin", 1), button("Profile", "mm:profile", 2)])
    }

    private func whereTo() async throws -> String {
        let dest = Settings.load().string("bot_alerts", "dm")
        if dest.isDecimalNumber { return dest }
        guard let who = owners.first else { throw Say("no owner") }
        return try await dmChannel(who)
    }

    private func dmChannel(_ who: String) async throws -> String {
        if let c = dm[who] { return c }
        let got = try await call("POST", "/users/@me/channels", ["recipient_id": who])
        guard let id = got["id"] as? String else { throw Say("no DM channel") }
        dm[who] = id
        return id
    }

    /// Biome starts only when pinged, to keep messages down. The summary only if it is set to come here.
    private func alert(_ a: Discord.Alert) {
        let cfg = Settings.load()
        if cfg.string("bot_alerts", "dm") == "off" { return }
        if a.area == "Summary" {
            if cfg["summary_bot"] as? Bool == false { return }
        } else if !a.ping && a.title.hasPrefix("Biome Started") { return }
        Task.detached { [weak self] in
            guard let self = self else { return }
            var e = self.embed(a.title, a.text, a.colour, fields: a.fields, image: a.shot == nil ? nil : "shot.png")
            e["author"] = ["name": a.area]
            await self.say(e, shot: a.shot)
        }
    }

    private func say(_ e: JSON, shot: Data? = nil, rows: [JSON]? = nil) async {
        do {
            let to = try await whereTo()
            try await call("POST", "/channels/\(to)/messages", body(e, rows, file: shot == nil ? nil : "shot.png"), file: shot.map { ("shot.png", $0) })
        } catch {
            Log.note("bot", "WARN alert_not_sent type=\(type(of: error)) code=\((error as? HTTPFail)?.code ?? 0)")
        }
    }

    // MARK: pause end and the stuck check

    private func tick() async {
        var look = 0.0, old: [Float]?, still = mono(), told = false
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(DiscordBot.TICK_S * 1e9))
            guard let m = macro, !Task.isCancelled else { return }
            let running = onMain { m.running }
            if pausedUntil > 0 && wall() >= pausedUntil {
                pausedUntil = 0
                if !running || Game.ABORT {                       // still stopping: it starts right after
                    do {
                        _ = try await startRun()
                        await say(embed("Pause over: starting", "", Discord.GOOD))
                    } catch {
                        await say(embed("Pause over: starting failed", "\(error)", Discord.BAD))
                    }
                }
            }
            let now = mono()
            let (on, minutes) = onMain { (m.prefs.botStuck, Double(m.prefs.stuckMinutes)) }
            if !(running && on) || (m.crackOn && m.inDimension) {     // waiting for Eden, a still screen is normal
                (old, still, told) = (nil, now, false)
                continue
            }
            if now < look { continue }
            look = now + DiscordBot.LOOK_S
            let img = Roblox.window() == nil ? RGBImage(width: 0, height: 0) : Game.grabClient()
            if img.isEmpty { continue }
            let small = img.resized(64, 36).gray()
            let same = old.map { o in o.count == small.count && zip(o, small).reduce(0.0) { $0 + Double(abs($1.0 - $1.1)) } / Double(o.count) < DiscordBot.SAME } ?? false
            if !same { (still, told) = (now, false) }
            old = small
            if !told && now - still >= minutes * 60 {
                told = true
                await say(embed("Roblox looks frozen", "Nothing has moved in Roblox for \(Discord.span(now - still))", Discord.BAD, image: "shot.png"),
                          shot: img.png(), rows: panel)
            }
        }
    }

    // MARK: what the commands do

    private func startRun() async throws -> JSON {
        guard let m = macro else { throw Say("MMacro is closing") }
        m.gaveUp = ""
        pausedUntil = 0                                           // started by hand: the pause is over
        onMainLater {                                             // a refusal's box waits on the Mac, not here
            m.fromDiscord = true
            if m.running { m.startAgain = Game.ABORT } else { m.start() }
            m.fromDiscord = false
        }
        try await Task.sleep(nanoseconds: UInt64(DiscordBot.REFUSE_S * 1e9))
        if !m.gaveUp.isEmpty { throw Say(m.gaveUp) }
        return embed("Starting", "", Discord.GOOD)
    }

    private func stopRun(close: Bool = false) -> JSON {
        pausedUntil = 0                                           // stopped for good, not till the pause ends
        guard let m = macro else { return embed("Stopping") }
        onMain { if m.running || close { m.stop("Stopped from Discord", close: close) } }
        return embed("Stopping", "", Discord.BAD)
    }

    private func canRejoin() throws {
        guard let m = macro else { throw Say("MMacro is closing") }
        let (on, link) = onMain { (m.prefs.autoReconnect, m.prefs.server) }
        if !on { throw Say("Turn on Auto Reconnect first: /setting auto_reconnect on") }
        if Game.deeplink(Game.tidyLink(link)) == nil { throw Say("Add a private server link first: /setting private_server") }
    }

    private func rejoinRun() throws -> JSON {
        try canRejoin()
        guard let m = macro, onMain({ m.running }) else { throw Say("MMacro is not running") }
        m.needRejoin = Watch.ASKED
        return embed("Rejoining", "", Discord.GOOD)
    }

    private func picture() throws -> Data {
        guard let png = Game.shotPNG() else { throw Say("Could not see Roblox. Is it open?") }
        return png
    }

    /// A screenshot as a JPEG at most 1280 wide: quick to send every few seconds.
    private func small() throws -> Data {
        guard Roblox.window() != nil else { throw Say("Could not see Roblox. Is it open?") }
        let img = Game.grabClient()
        let k = min(1, 1280 / Double(max(1, img.width)))
        guard let cg = (k < 1 ? img.scaled(k) : img).cgImage(),
              let jpg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else {
            throw Say("Could not see Roblox. Is it open?")
        }
        return jpg
    }

    private func clock(_ t: Double) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    private func statusEmbed() -> JSON {
        guard let m = macro else { return embed("Closing") }
        let (running, phase) = onMain { (m.running, m.phase) }
        var fields = [(String, String, Bool)]()
        if running { fields.append(("Run time", Discord.span(wall() - m.runWall), true)) }
        if pausedUntil > 0 { fields.append(("Paused until", clock(pausedUntil), true)) }
        if running && !m.biomeNow.isEmpty {
            fields.append(("Biome", "\(Discord.baseBiome(m.biomeNow).pretty) (\(m.biomeAt > 0 ? Discord.span(wall() - m.biomeAt) : "-"))", true))
        }
        let recent = Stats.history().suffix(5).reversed().map { "\($0.biome.pretty) \(clock($0.at))" }.joined(separator: ", ")
        if !recent.isEmpty { fields.append(("Recent biomes", recent, false)) }
        if running { return embed("Running", phase, Discord.GOOD, fields: fields) }
        let why = !m.gaveUp.isEmpty ? m.gaveUp : m.stopWhy
        return embed("Stopped", why.isEmpty ? "" : "Last stop: \(why)", Discord.BAD, fields: fields)
    }

    private func profiles() -> [String] {
        let mine = Prefs.profileNames()
        return mine + Prefs.PRESETS.map { $0.0 }.filter { !mine.contains($0) }
    }

    private func loadProfile(_ name: String) throws -> JSON {
        guard let p = macro?.prefs else { throw Say("MMacro is closing") }
        let ok = onMain { () -> Bool in
            if Prefs.profileNames().contains(name) { return p.loadProfile(name) }
            if Prefs.PRESETS.contains(where: { $0.0 == name }) { p.preset(name); return true }
            return false
        }
        if !ok { throw Say("No profile called \(name)") }
        return embed("Loaded \(name)", "", Discord.GOOD)
    }

    /// Settings Discord may change: not the links to your webhook, the bot itself or saved orders.
    private static func changeable(_ key: String) -> Bool {
        !key.hasPrefix("bot_") && !["webhook_url", "pop_order", "buy_orders", "buy_list", "fischl_skip_set", "low_end", "pc_speed_v"].contains(key)
    }

    private func settings() -> JSON { macro.map { m in onMain { m.prefs.snapshot() } } ?? [:] }

    private func shown(_ v: Any?) -> String {
        guard let v = v else { return "(empty)" }
        if let s = v as? String { return s.isEmpty ? "(empty)" : s.prefixed(900) }
        if let n = v as? NSNumber { return jsonKind(v) == jsonKind(true) ? (n.boolValue ? "on" : "off") : "\(n)" }
        return ((try? JSONSerialization.data(withJSONObject: v, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "\(v)").prefixed(900)
    }

    /// "on", "3", "Glitched" or JSON for lists, as the setting's kind wants.
    private func valueOf(_ key: String, _ text: String, like old: Any) throws -> Any {
        let t = text.trimmed
        if jsonKind(old) == jsonKind(true) {
            let l = t.lowercased()
            if !["on", "off", "true", "false", "yes", "no"].contains(l) { throw Say("\(key) can only be on or off") }
            return ["on", "true", "yes"].contains(l)
        }
        if old is NSNumber {
            guard let d = Double(t), d.isFinite else { throw Say("\(key) needs a number") }
            return d == d.rounded() && abs(d) < 1e15 ? Int(d) as Any : d
        }
        if old is [Any] || old is JSON {
            if let j = try? JSONSerialization.jsonObject(with: Data(t.utf8)), jsonKind(j) == jsonKind(old) { return j }
            if old is JSON { throw Say("\(key) needs JSON") }
            return t.components(separatedBy: ",").map { $0.trimmed }.filter { !$0.isEmpty }
        }
        return t
    }

    private func change(_ key: String, _ v: Any) {
        guard let p = macro?.prefs else { return }
        onMain { p.put([key: v]) }
    }

    private func switches() -> [JSON] {
        let s = settings()
        return grid(DiscordBot.FEATURES.map { button($0.1, "mm:f:" + $0.0, s.bool($0.0) ? 3 : 2) })
    }

    private func statsEmbed(_ view: String) -> JSON {
        var got: Stats.Summary?
        if view == "Last run" {
            got = macro?.stats.map { $0.summary(mono()) }
            if got == nil {
                let run = Stats.lastRun(Stats.load())
                if !run.isEmpty { got = Stats.total(run, 0, wall() + 1) }
            }
        } else if let (a, b) = Stats.span(view) {
            got = Stats.total(Stats.load(), a, b)
        }
        guard let s = got, !s.c.isEmpty || s.s > 0 else { return embed("No stats for \(view) yet") }
        let (tiles, sections) = Stats.layout(s)
        var fields = tiles.map { ($0.0, $0.1, true) }
        for sec in sections {
            let lines = sec.rows.filter { !$0.1.isEmpty && $0.1 != "0" }.map { "\($0.0): \($0.1)" }
            if !lines.isEmpty { fields.append((sec.title, lines.joined(separator: "\n"), lines.count < 6)) }
        }
        return embed("Stats: \(view)", fields: fields)
    }

    private func biomesEmbed() -> JSON {
        let seen = Stats.seenSummary().0, n = seen.reduce(0) { $0 + $1.1 }
        let last = Stats.history().suffix(10).reversed().map { "\(clock($0.at)) \($0.biome.pretty)" }
        return embed("Biomes (\(n) seen)", fields: [
            ("Count", seen.isEmpty ? "None yet" : seen.prefix(20).map { "\($0.0.pretty): \($0.1)" }.joined(separator: "\n"), true),
            ("Latest", last.isEmpty ? "None yet" : last.joined(separator: "\n"), true)])
    }

    // MARK: shut down or restart

    private var power: DispatchWorkItem?

    /// macOS has no timed shutdown without admin rights, so MMacro waits the minute itself; cancel stops it.
    private func pc(_ action: String) -> JSON {
        power?.cancel()
        power = nil
        if action == "cancel" { return embed("Cancelled", "", Discord.BAD) }
        let work = DispatchWorkItem {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "tell application \"System Events\" to \(action == "restart" ? "restart" : "shut down")"]
            try? p.run()
        }
        power = work
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: work)
        return embed(action == "restart" ? "Restarting in 60 s" : "Shutting down in 60 s", "/pc cancel stops it", Discord.BAD)
    }

    private func closeApp() -> JSON {
        guard let m = macro else { return embed("Closing MMacro") }
        if onMain({ m.running }) {
            _ = stopRun()
            return embed("Stopping", "MMacro was running, so it stops first. Then use /close again.", Discord.BAD)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NSApp.terminate(nil) }
        return embed("Closing MMacro", "", Discord.BAD)
    }

    // MARK: live view

    /// Edits one message with a new picture every few seconds, pinned while it runs where the bot may pin.
    private func startLive(_ edit: @escaping (JSON, Data?) async throws -> Void, pin: String?, minutes: Int?, every: Double, cap: Double?) {
        live?.cancel()
        live = Task.detached { [weak self] in
            guard let self = self else { return }
            if let p = pin { _ = try? await self.call("PUT", p) }
            let start = mono()
            let end = min(minutes.map { start + Double($0) * 60 } ?? .infinity, cap.map { start + $0 } ?? .infinity)
            var wait = every, idle = false
            while mono() < end && !Task.isCancelled {
                let t0 = mono()
                do {
                    if minutes == nil, !(self.macro.map { m in onMain { m.running } } ?? false) {
                        if !idle {
                            try await edit(self.embed("Live view paused", "MMacro is not running. Pictures come back when it starts"), nil)
                            idle = true
                        }
                    } else {
                        idle = false
                        let left = end == .infinity ? "while MMacro runs" : "until \(self.clock(wall() + end - t0))"
                        try await edit(self.embed("Live view", "A new picture every \(Int(every)) s, \(left)", image: "live.jpg"), try self.small())
                        wait = every
                    }
                } catch let e as HTTPFail where e.code == 404 {
                    return                                        // the message was deleted
                } catch {
                    wait = min(max(wait, DiscordBot.LIVE_S) * 2, DiscordBot.LIVE_SLOW_S)
                }
                try? await Task.sleep(nanoseconds: UInt64(max(0.2, min(wait - (mono() - t0), end - mono())) * 1e9))
            }
            if let p = pin { _ = try? await self.call("DELETE", p) }
            if !Task.isCancelled {
                try? await edit(self.embed("Live view ended", (cap != nil ? "Discord lets an app keep a message here for 15 minutes. " : "") + "/live to watch again"), nil)
            }
        }
    }

    // MARK: interactions

    private func interaction(_ i: JSON) async {
        guard let id = i["id"] as? String, let tok = i["token"] as? String else { return }
        let user = ((i["member"] as? JSON)?["user"] as? JSON) ?? (i["user"] as? JSON) ?? [:]
        let who = user["id"] as? String ?? ""
        let callback = "/interactions/\(id)/\(tok)/callback", original = "/webhooks/\(appID)/\(tok)/messages/@original"
        let data = i["data"] as? JSON ?? [:], kind = (i["type"] as? NSNumber)?.intValue ?? 0
        let quiet = (i["context"] as? NSNumber)?.intValue != 1        // only you see the reply, except in your DM with the bot
        if !owners.contains(who) {
            _ = try? await call("POST", callback, kind == 4 ? ["type": 8, "data": ["choices": [JSON]()]]
                                : ["type": 4, "data": ["embeds": [embed("Only the owner of this MMacro can use this bot", "", Discord.BAD)], "flags": 64]], auth: false)
            return
        }
        /// The answer so far is a placeholder; this fills it in.
        func answer(_ e: JSON, _ rows: [JSON]? = nil, file: (String, Data)? = nil) async throws {
            try await call("PATCH", original, body(e, rows, file: file?.0), file: file, auth: false)
        }
        do {
            switch kind {
            case 4: try await autocomplete(data, callback)
            case 2:
                let name = data["name"] as? String ?? ""
                let open = name == "status"
                try await call("POST", callback, ["type": 5, "data": ["flags": quiet && !open ? 64 : 0]], auth: false)
                do { try await command(name, data, i, who, original, answer) } catch { try await answer(embed(reason(error).capitalisedFirst, "", Discord.BAD)) }
            case 3:
                let cid = data["custom_id"] as? String ?? ""
                let stays = cid == "mm:refresh" || cid.hasPrefix("mm:f:") || cid.hasPrefix("mm:sure:") || cid == "mm:pick" || cid == "mm:live:stop"
                try await call("POST", callback, stays ? ["type": 6] : ["type": 5, "data": ["flags": quiet ? 64 : 0]], auth: false)
                do { try await pressed(cid, data, answer) } catch { try await answer(embed(reason(error).capitalisedFirst, "", Discord.BAD)) }
            default: break
            }
        } catch {
            Log.note("bot", "ERROR command_failed type=\(type(of: error)) code=\((error as? HTTPFail)?.code ?? 0)")
        }
    }

    private func reason(_ e: Error) -> String {
        if let s = e as? Say { return s.description }
        return "Something went wrong: \(type(of: e))"
    }

    private typealias Answer = (JSON, [JSON]?, (String, Data)?) async throws -> Void

    private func autocomplete(_ data: JSON, _ callback: String) async throws {
        let opts = data["options"] as? [JSON] ?? []
        let typed = (opts.first { ($0["focused"] as? NSNumber)?.boolValue == true }?["value"] as? String ?? "").lowercased()
        let all = data["name"] as? String == "profile" ? profiles() : settings().keys.filter(DiscordBot.changeable).sorted()
        let got = all.filter { typed.isEmpty || $0.lowercased().contains(typed) }.prefix(25).map { ["name": $0.prefixed(100), "value": $0.prefixed(100)] }
        try await call("POST", callback, ["type": 8, "data": ["choices": Array(got)]], auth: false)
    }

    /// A button or menu under one of our messages.
    private func pressed(_ id: String, _ data: JSON, _ answer: Answer) async throws {
        if id.hasPrefix("mm:f:") {
            let key = String(id.dropFirst(5))
            guard DiscordBot.FEATURES.contains(where: { $0.0 == key }) else { return }
            change(key, !settings().bool(key))
            return try await answer(embed("Features", "Green is on. Press a feature to switch it."), switches(), nil)
        }
        switch id {
        case "mm:start": try await answer(try await startRun(), nil, nil)
        case "mm:stop": try await answer(stopRun(), nil, nil)
        case "mm:shot": try await answer(embed("Screenshot", image: "shot.png"), nil, ("shot.png", try picture()))
        case "mm:refresh": try await answer(statusEmbed(), panel, nil)
        case "mm:rejoin": try await answer(try rejoinRun(), nil, nil)
        case "mm:profile":
            let menu: JSON = ["type": 3, "custom_id": "mm:pick", "placeholder": "Profile",
                              "options": profiles().prefix(25).map { ["label": $0.prefixed(100), "value": $0.prefixed(100)] }]
            try await answer(embed("Load a profile"), [["type": 1, "components": [menu]]], nil)
        case "mm:pick": try await answer(try loadProfile((data["values"] as? [String])?.first ?? ""), [], nil)
        case "mm:live:stop":
            live?.cancel()
            live = nil
            try await answer(embed("Live view stopped", "/live to watch again"), [], nil)
        case "mm:sure:close": try await answer(closeApp(), [], nil)
        case "mm:sure:shutdown": try await answer(pc("shutdown"), [], nil)
        case "mm:sure:restart": try await answer(pc("restart"), [], nil)
        case "mm:sure:no": try await answer(embed("Cancelled"), [], nil)
        default: break
        }
    }

    private func sure(_ what: String) -> [JSON] { grid([button("Confirm", "mm:sure:" + what, 4), button("Cancel", "mm:sure:no", 2)]) }

    private func command(_ name: String, _ data: JSON, _ i: JSON, _ who: String, _ original: String, _ answer: @escaping Answer) async throws {
        var opts = JSON()
        for o in data["options"] as? [JSON] ?? [] { if let n = o["name"] as? String { opts[n] = o["value"] } }
        let int = { (k: String) in (opts[k] as? NSNumber)?.intValue }
        switch name {
        case "status": try await answer(statusEmbed(), panel, nil)
        case "start": try await answer(try await startRun(), nil, nil)
        case "stop": try await answer(stopRun(), nil, nil)
        case "restart":
            _ = stopRun()
            let end = mono() + 90
            while mono() < end, macro.map({ m in onMain { m.running } }) == true { try await Task.sleep(nanoseconds: 1_000_000_000) }
            if macro.map({ m in onMain { m.running } }) == true { throw Say("MMacro is still stopping after 90 seconds. Try again soon") }
            try await answer(try await startRun(), nil, nil)
        case "rejoin": try await answer(try rejoinRun(), nil, nil)
        case "screenshot": try await answer(embed("Screenshot", image: "shot.png"), nil, ("shot.png", try picture()))
        case "stats": try await answer(statsEmbed(opts["view"] as? String ?? "Last run"), nil, nil)
        case "biomes": try await answer(biomesEmbed(), nil, nil)
        case "logs":
            guard let data = FileManager.default.contents(atPath: Paths.logFile) else { throw Say("No logs.txt yet") }
            if (opts["whole_file"] as? NSNumber)?.boolValue == true {
                return try await answer(embed("logs.txt"), nil, ("logs.txt", Data(BugReport.clean(String(decoding: data, as: UTF8.self)).utf8)))
            }
            let n = min(200, max(1, int("lines") ?? 25))
            let tail = BugReport.clean(String(decoding: data.suffix(200_000), as: UTF8.self)).split(separator: "\n").suffix(n).joined(separator: "\n")
            if tail.count < 3900 {
                try await answer(embed("Last \(n) lines of logs.txt", "```\n\(tail.replacingOccurrences(of: "```", with: "'''"))\n```"), nil, nil)
            } else {
                try await answer(embed("Last \(n) lines of logs.txt"), nil, ("logs_tail.txt", Data(tail.utf8)))
            }
        case "setting":
            let key = opts["key"] as? String ?? ""
            guard DiscordBot.changeable(key), let old = settings()[key] else { throw Say("No setting called \(key)") }
            guard let v = opts["value"] as? String else { return try await answer(embed(key, shown(old)), nil, nil) }
            change(key, try valueOf(key, v, like: old))
            try await answer(embed("\(key) set", shown(settings()[key]), Discord.GOOD), nil, nil)
        case "features": try await answer(embed("Features", "Green is on. Press a feature to switch it."), switches(), nil)
        case "profile": try await answer(try loadProfile(opts["name"] as? String ?? ""), nil, nil)
        case "alerts":
            let to = opts["where"] as? String ?? "dm"
            let dest = to == "here" ? (i["channel_id"] as? String ?? "dm") : to
            if let p = macro?.prefs { onMain { p.botAlerts = dest; p.save() } }
            let title = to == "here" ? "Alerts come to this channel" : to == "off" ? "No alerts" : "Alerts come to your DMs"
            try await answer(embed(title, "Same messages as the webhook: start and stop, rare biomes, merchants, Eden, clips, reconnects and problems."
                + (to == "here" ? " Merchant alerts have the private server link, so everyone here can use it." : ""), Discord.GOOD), nil, nil)
        case "close": try await answer(embed("Close MMacro?"), sure("close"), nil)
        case "pc":
            let action = opts["action"] as? String ?? "cancel"
            if action == "cancel" { return try await answer(pc("cancel"), nil, nil) }
            try await answer(embed("\(action == "restart" ? "Restart" : "Shut down") the Mac?"), sure(action), nil)
        case "live":
            let minutes = int("minutes"), every = Double(min(60, max(1, int("seconds") ?? Int(DiscordBot.LIVE_S))))
            let stop = grid([button("Stop live view", "mm:live:stop", 4)])
            var channel = i["channel_id"] as? String ?? ""
            var msg = try? await call("POST", "/channels/\(channel)/messages", body(embed("Live view", "Starting"), stop))
            if msg == nil && i["guild_id"] == nil {                 // a private chat the bot isn't in: your DMs
                channel = try await dmChannel(who)
                msg = try await call("POST", "/channels/\(channel)/messages", body(embed("Live view", "Starting"), stop))
            }
            if let id = msg?["id"] as? String {
                let path = "/channels/\(channel)/messages/\(id)"
                startLive({ [weak self] e, jpg in
                    guard let self = self else { return }
                    try await self.call("PATCH", path, self.body(e, nil, file: jpg == nil ? nil : "live.jpg"), file: jpg.map { ("live.jpg", $0) })
                }, pin: "/channels/\(channel)/pins/\(id)", minutes: minutes, every: every, cap: nil)
                try await answer(embed("Live view on", (minutes.map { "For \($0) minutes" } ?? "Runs while MMacro runs")
                                       + ". Press Stop live view under it to end it.", Discord.GOOD), nil, nil)
            } else {                                                // a server the bot isn't in: this answer itself, 15 minutes at most
                startLive({ e, jpg in try await answer(e, jpg == nil ? [] : stop, jpg.map { ("live.jpg", $0) }) },
                          pin: nil, minutes: minutes, every: every, cap: DiscordBot.TOKEN_S)
            }
        case "pause":
            let minutes = min(1440, max(1, int("minutes") ?? 30)), close = (opts["close_roblox"] as? NSNumber)?.boolValue == true
            if close { try canRejoin() }                            // else nothing could open it again
            _ = stopRun(close: close)
            pausedUntil = wall() + Double(minutes) * 60
            try await answer(embed("Paused until \(clock(pausedUntil))", (close ? "Roblox closes too, and opens again then. " : "")
                                   + "/resume starts it sooner", Discord.BAD), nil, nil)
        case "resume": try await answer(try await startRun(), nil, nil)
        case "summary":
            let n = max(0, int("minutes") ?? 60)
            if let p = macro?.prefs { onMain { if n > 0 { p.summaryMin = String(max(5, n)) }; p.summaryOn = n > 0; p.save() } }
            try await answer(n > 0 ? embed("A summary every \(max(5, n)) minutes while MMacro runs", "", Discord.GOOD) : embed("Off", "", Discord.BAD), nil, nil)
        case "stuck":
            let n = max(0, int("minutes") ?? 10)
            if let p = macro?.prefs { onMain { if n > 0 { p.botStuckMin = String(max(3, n)) }; p.botStuck = n > 0; p.save() } }
            try await answer(n > 0 ? embed("A ping when Roblox looks frozen for \(max(3, n)) minutes", "", Discord.GOOD) : embed("Off", "", Discord.BAD), nil, nil)
        case "help":
            try await answer(embed("MMacro commands", "Type / and pick one. Numbers are in minutes", fields: DiscordBot.HELP.map { ($0.0, $0.1, false) }), nil, nil)
        default: throw Say("No command called \(name)")
        }
    }

    /// The slash commands, as Discord wants them.
    private func commands() -> [JSON] {
        func cmd(_ name: String, _ text: String, _ options: [JSON] = []) -> JSON {
            ["name": name, "description": text.prefixed(100), "type": 1, "options": options, "contexts": [0, 1, 2], "integration_types": [0, 1]]
        }
        func opt(_ name: String, _ text: String, _ type: Int, must: Bool = false, _ more: JSON = [:]) -> JSON {
            (["name": name, "description": text.prefixed(100), "type": type, "required": must] as JSON).merging(more) { $1 }
        }
        func pick(_ v: [String]) -> JSON { ["choices": v.map { ["name": $0, "value": $0] }] }
        return [
            cmd("status", "Running or stopped, the biome and run time, with Start and Stop buttons"),
            cmd("start", "Start MMacro"), cmd("stop", "Stop MMacro"), cmd("restart", "Stop MMacro, then start it again"),
            cmd("rejoin", "Close Roblox and rejoin the private server"),
            cmd("screenshot", "A picture of Roblox right now"),
            cmd("live", "A picture of Roblox that keeps updating while MMacro runs", [
                opt("minutes", "Stop after this many minutes (empty = never)", 4, ["min_value": 1, "max_value": 720]),
                opt("seconds", "Seconds between pictures (1 to 60, usually 5)", 4, ["min_value": 1, "max_value": 60])]),
            cmd("stats", "How many fish, points, items, merchants and biomes", [opt("view", "Which days", 3, pick(Stats.VIEWS.filter { $0 != "Custom" }))]),
            cmd("biomes", "Biomes MMacro saw, and the latest ones"),
            cmd("logs", "Last lines of logs.txt, or the whole file", [
                opt("lines", "How many lines", 4, ["min_value": 1, "max_value": 200]), opt("whole_file", "Send the whole file", 5)]),
            cmd("setting", "See or change any MMacro setting", [
                opt("key", "Setting name", 3, must: true, ["autocomplete": true]),
                opt("value", "on/off, a number, text, or a list (GLITCHED, DREAMSPACE)", 3)]),
            cmd("features", "Turn features on and off with buttons"),
            cmd("profile", "Load a saved or built-in profile (Idle, Fishing, Eden)", [opt("name", "Profile", 3, must: true, ["autocomplete": true])]),
            cmd("alerts", "Send alerts to your DMs, this channel or nowhere", [opt("where", "Where alerts go", 3, must: true, pick(["dm", "here", "off"]))]),
            cmd("summary", "A summary every few minutes while MMacro runs (0 = off)", [opt("minutes", "Minutes", 4, must: true, ["min_value": 0, "max_value": 1440])]),
            cmd("stuck", "Ping with a picture when Roblox looks frozen for this many minutes (0 = off)", [opt("minutes", "Minutes", 4, must: true, ["min_value": 0, "max_value": 240])]),
            cmd("pause", "Stop now, start again after some minutes", [
                opt("minutes", "Start again after this many minutes", 4, must: true, ["min_value": 1, "max_value": 1440]),
                opt("close_roblox", "Close Roblox too. It opens again by itself", 5)]),
            cmd("resume", "End the pause and start now"),
            cmd("close", "Close MMacro on the Mac"),
            cmd("pc", "Shut down or restart the Mac after 60 seconds, or cancel it", [opt("action", "What to do", 3, must: true, pick(["shutdown", "restart", "cancel"]))]),
            cmd("help", "What each command does, in plain words"),
        ]
    }
}
