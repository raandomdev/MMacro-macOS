import Foundation

/// Discord webhook posts (app.py's Discord section).
enum Discord {
    static let FOOTER = "Join Manas Biome Support/Hunt Server"
    static let INVITE = "https://discord.gg/oppression"
    static let TESTERS = ["Forsakened One", "Daniel", "Slpxy", "Nova", "imsomeone", "Evil Talin Siran", "ghost",
                          "███'█_Guest", "delta_likes_cats_xd"]
    static let GOOD = 0x57F287, BAD = 0xED4245, INFO = 0x8A8F98, BIOME = 0x58B9FF, GOLD = 0xFFD700

    /// Biomes in menu order, with their embed colours.
    static let BIOME_COLOURS: [(String, Int)] = [
        ("NORMAL", 0xB5BAC1), ("WINDY", 0x9ED9FF), ("RAINY", 0x4A7BD0), ("SNOWY", 0xDCEBFF), ("SAND STORM", 0xE0A85A),
        ("HELL", 0xC0392B), ("STARFALL", 0x6C7BFF), ("CORRUPTION", 0x8E44AD), ("NULL", 0x6B6B6B), ("HEAVEN", 0xFFE89A),
        ("LOST FOREST", 0x2E8B57), ("GLITCHED", 0x3BE37A), ("DREAMSPACE", 0xE86AF0), ("CYBERSPACE", 0x2FD3FF),
        ("SINGULARITY", 0x4B1E8C), ("THE RADIANT FOREST", 0xFFF1A8),
        ("GRAVEYARD", 0x5E6B5A), ("PUMPKIN MOON", 0xFF7A1A), ("BLOOD RAIN", 0x8B0A1A),      // events
        ("うっせぇわ", 16720694), ("唱", 16757286), ("踊", 3003903), ("ビバリウム", 10081003), ("モンストロ", 14107391),   // Ado's Concert
    ]
    /// Ado's Concert songs: how long each one lasts, in seconds.
    static let CONCERTS: [String: Double] = ["うっせぇわ": 191, "唱": 189, "踊": 208, "ビバリウム": 271, "モンストロ": 193]
    /// The Halloween event is over: these are left out of the biome pickers.
    static let HALLOWEEN: Set<String> = ["GRAVEYARD", "PUMPKIN MOON", "BLOOD RAIN"]
    static let PING: Set<String> = ["GLITCHED", "DREAMSPACE", "CYBERSPACE", "SINGULARITY"]
    static let RARE = ["GLITCHED", "DREAMSPACE", "CYBERSPACE"]       // @everyone unless you pick otherwise, never off
    static let CLIP_COLOURS: [(Int, Int)] = [(10_000_000_000, 0xFFC94D), (1_000_000_000, 0xB38CFF),
                                             (100_000_000, 0x58B9FF), (1, GOOD)]     // by rarity
    static let MERCHANT_COLOURS: [String: Int] = ["Rin": 0xFF8C00, "Mari": 0xFFD700, "Jester": 0x9B59B6]

    /// Event biomes may come as '(Event) Graveyard'.
    static func baseBiome(_ name: String) -> String {
        Re.sub("^\\W*EVENT\\W*", "", name.uppercased()).trimmed
    }

    static func biomeColour(_ name: String) -> Int {
        let b = baseBiome(name)
        return BIOME_COLOURS.first { $0.0 == b }?.1 ?? BIOME
    }

    static func isRare(_ name: String) -> Bool {
        let s = name.uppercased().replacingOccurrences(of: " ", with: "")
        return PING.contains { s.contains($0) }
    }

    static func pingsEveryone(_ name: String) -> Bool { RARE.contains(baseBiome(name).replacingOccurrences(of: " ", with: "")) }

    /// Mention text for a biome start ("" = post only), nil = send nothing. Setting biome_pings: {biome: "off" |
    /// "post" | "everyone" | ids}, an id with & in front is a role.
    static func biomePing(_ name: String, alert: Bool = true) -> String? {
        var mode = (Settings.load().dict("biome_pings")?[baseBiome(name)] as? String) ?? "auto"
        if mode.isEmpty || mode == "auto" || (mode == "off" && pingsEveryone(name)) {      // rare ones are never off
            mode = pingsEveryone(name) ? "everyone" : "post"
        }
        return mentions(mode, alert: alert)
    }

    /// The same for a merchant (setting merchant_pings); unset = post only.
    static func merchantPing(_ name: String) -> String? {
        let mode = (Settings.load().dict("merchant_pings")?[name] as? String) ?? ""
        return mentions(mode.isEmpty ? "post" : mode)
    }

    static func mentions(_ mode: String, alert: Bool = true) -> String? {
        if mode == "off" { return nil }
        if !alert || mode == "post" { return "" }
        if mode == "everyone" { return "@everyone" }
        return Re.findall("&?\\d{15,25}", mode).map { $0.hasPrefix("&") ? "<@&\($0.dropFirst())>" : "<@\($0)>" }.joined(separator: " ")
    }

    static func mention(_ userID: String) -> String {
        let id = userID.filter { $0.isASCII && $0.isNumber }
        return id.isEmpty ? "" : "<@\(id)>"
    }

    /// 3h 12m, 47m or <1m.
    static func span(_ seconds: Double) -> String {
        let m = Int(max(0, seconds)) / 60
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : (m > 0 ? "\(m)m" : "<1m")
    }

    static func cleanURL(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    static func serverField(_ link0: String) -> String {
        let link = link0.trimmed
        if link.isEmpty { return "No private server link" }
        if (link.hasPrefix("https://") || link.hasPrefix("http://")) && !link.contains(" ") {
            return "[Join](\(link.prefixed(900)))"
        }
        return link.prefixed(1000)
    }

    static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.000'Z'"
        return f.string(from: Date(timeIntervalSince1970: Macro.utcNow()))
    }

    static let logo: Data? = {
        guard let img = RGBImage.load(png: "axolotl") else { return nil }
        return img.png()
    }()

    /// Posts on a background thread; `files` [name: png] go as attachment://name.
    static func post(_ url: String, _ payload: [String: Any], files: [String: Data] = [:],
                     onError: ((String) -> Void)? = { Log.note("discord", $0) }, onOK: (() -> Void)? = nil, go: Int = 1) {
        guard let u = URL(string: url), u.scheme == "https" else { return }
        var req = URLRequest(url: u, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("SolsBiomeLogger/1.0", forHTTPHeaderField: "User-Agent")
        let json = Data(jsonString(payload).utf8)
        if files.isEmpty {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = json
        } else {
            let b = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            var body = Data()
            body.append(Data("--\(b)\r\nContent-Disposition: form-data; name=\"payload_json\"\r\nContent-Type: application/json\r\n\r\n".utf8))
            body.append(json)
            body.append(Data("\r\n".utf8))
            for (i, (name, png)) in files.sorted(by: { $0.key < $1.key }).enumerated() {
                body.append(Data(("--\(b)\r\nContent-Disposition: form-data; name=\"files[\(i)]\"; filename=\"\(name)\"\r\n"
                                  + "Content-Type: image/png\r\n\r\n").utf8))
                body.append(png)
                body.append(Data("\r\n".utf8))
            }
            body.append(Data("--\(b)--\r\n".utf8))
            req.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        URLSession.shared.dataTask(with: req) { _, response, error in
            if let e = error {
                onError?("webhook failed: \(e.localizedDescription)")
            } else if let http = response as? HTTPURLResponse, http.statusCode == 429, go < 4 {     // Discord asked us to slow down
                let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 1
                DispatchQueue.global().asyncAfter(deadline: .now() + min(60, max(1, wait))) {
                    post(url, payload, files: files, onError: onError, onOK: onOK, go: go + 1)
                }
            } else if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                onError?("webhook failed: HTTP \(http.statusCode)")
            } else {
                onOK?()
            }
        }.resume()
    }

    // MARK: is the webhook still there

    enum Health: String {
        case none = "", checking = "Checking…", ok = "Working"
        case bad = "Not working. Deleted, or the link is wrong"
        case unknown = "Could not check right now", other = "Could not check. Not a Discord link"
    }

    /// Reads the webhook's details from Discord, so nothing is posted.
    static func check(_ url0: String, _ done: @escaping (Health) -> Void) {
        let url = cleanURL(url0)
        if url.isEmpty { return done(.none) }
        let hook = Re.match("https://(?:(?:ptb|canary)\\.)?discord(?:app)?\\.com/api/(?:v\\d+/)?webhooks/(\\d+)/([\\w-]+)", url)
        guard let h = hook, let id = h[1], let key = h[2], let u = URL(string: "https://discord.com/api/webhooks/\(id)/\(key)") else {
            return done(Re.search("discord(?:app)?\\.com", url) != nil || !url.hasPrefix("https://") ? .bad : .other)
        }
        var req = URLRequest(url: u, timeoutInterval: 10)
        req.setValue("SolsBiomeLogger/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in      // never logged: it can hold the link
            let d = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let code = (d?["code"] as? NSNumber)?.intValue
            // 10015 unknown webhook, 50027 invalid token
            done(d?["id"] as? String == id ? .ok : code == 10015 || code == 50027 ? .bad : .unknown)
        }.resume()
    }

    /// The Discord bot also gets every message (it decides which go out).
    struct Alert { let title: String, text: String, colour: Int, area: String, fields: [(String, String, Bool)], ping: Bool, shot: Data? }
    @Locked static var bot: ((Alert) -> Void)? = nil

    /// Posts one embed. `ping` = mentions text, `shot` = PNG under it.
    static func event(_ url: String, _ title: String, _ description: String = "", _ colour: Int = INFO,
                      area: String = "Macro", fields: [(String, String, Bool)] = [], ping: String = "",
                      shot: Data? = nil, footer: Bool = true, onError: ((String) -> Void)? = { Log.note("discord", $0) },
                      onOK: (() -> Void)? = nil) {
        bot?(Alert(title: title, text: description, colour: colour, area: area, fields: fields, ping: !ping.isEmpty, shot: shot))
        if url.isEmpty { return }
        var author: [String: Any] = ["name": "MMacro · \(area)", "url": INVITE]
        var embed: [String: Any] = ["title": title.prefixed(256), "color": colour, "timestamp": timestamp()]
        var files = [String: Data]()
        if let l = logo {
            files["logo.png"] = l
            author["icon_url"] = "attachment://logo.png"
        }
        embed["author"] = author
        if !description.isEmpty { embed["description"] = description.prefixed(4000) }
        var all = fields
        if footer { all.append(("\u{200b}", "-# [\(FOOTER)](\(INVITE))", false)) }
        if !all.isEmpty {
            embed["fields"] = all.map { f -> [String: Any] in
                ["name": f.0, "value": f.1.isEmpty ? "-" : f.1.prefixed(1024), "inline": f.2]
            }
        }
        if let s = shot {
            files["shot.png"] = s
            embed["image"] = ["url": "attachment://shot.png"]
        }
        post(url, ["content": ping, "embeds": [embed]], files: files, onError: onError, onOK: onOK)
    }

    /// `ping` = mentions text. Run and server times when given.
    static func biome(_ url: String, _ name: String, ping: String = "", server: String = "", running: Double? = nil,
                      here: Double? = nil, shot: Data? = nil) {
        var fields = [("Private server", serverField(server), true)]
        if let r = running, let h = here { fields += [("Running", span(r), true), ("This server", span(h), true)] }
        var found = "Found <t:\(Int(Macro.utcNow())):R>"
        if let song = CONCERTS[baseBiome(name)] { found += "\nEnds <t:\(Int(Macro.utcNow() + song)):R>" }   // a concert song
        event(url, "Biome Started - \(name.pretty)", found, biomeColour(name), area: "Biome",
              fields: fields, ping: ping, shot: shot, footer: false)
    }

    static func merchant(_ url: String, _ name: String, server: String = "") {
        guard let ping = merchantPing(name) else { return }
        event(url, "Merchant Arrived - \(name)", "Found <t:\(Int(Macro.utcNow())):R>", MERCHANT_COLOURS[name] ?? GOLD, area: "Merchant",
              fields: [("Private server", serverField(server), true)], ping: ping, footer: false)
    }

    /// Posts a screenshot of Roblox.
    static func shot(_ url: String, _ title: String, _ colour: Int, ping: String = "", detail: String = "",
                     area: String = "Macro", fields: [(String, String, Bool)] = []) {
        if url.isEmpty && bot == nil { return }
        event(url, title, detail, colour, area: area, fields: fields, ping: mention(ping), shot: Game.shotPNG())
    }
}
