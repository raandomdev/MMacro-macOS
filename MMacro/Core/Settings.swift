import Foundation

/// Where MMacro keeps its files: ~/Library/Application Support/MMacro (Windows used %LOCALAPPDATA%\MMacro).
enum Paths {
    static let appDir: String = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Library/Application Support")
        return (base as NSString).appendingPathComponent("MMacro")
    }()
    static var configFile: String { (appDir as NSString).appendingPathComponent("config.json") }
    static var historyFile: String { (appDir as NSString).appendingPathComponent("history.jsonl") }
    static var logFile: String { (appDir as NSString).appendingPathComponent("logs.txt") }
    static var clipDir: String { (appDir as NSString).appendingPathComponent("clips") }
    static func inApp(_ name: String) -> String { (appDir as NSString).appendingPathComponent(name) }

    static func ensureAppDir() {
        // settings hold links and the bot's token: this user only
        try? FileManager.default.createDirectory(atPath: appDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    static let home = NSHomeDirectory()
}

/// game.py's settings: a JSON object, anything unreadable or of the wrong type left at its default.
enum Settings {
    static let defaults: [String: Any] = [
        "webhook_url": "",
        "cooldown_seconds": 300,
        "auto_items": true,         // SC and BR
        "anti_afk": true,
        "clicks": [String: Any](),
        "private_server": "",
        "auto_reconnect": false,
        "low_end": false,
        "rejoin_browser": false,
        "eden_on": false,
        "eden_ping": "",            // Discord user id to ping
        "eden_record": false,       // record 60 s when Eden shows
        "eden_path": true,          // walk to Eden and sign the contract
        "merchant_on": false,       // spots merchants via Roblox's cache
        "collect_on": false,
        "collect_merchants": ["Jester", "Mari"],
        "buy_items": [String: Any](),
        "buy_list": "",
        "fish_on": false,
        "fish_vip": true,
        "fischl_on": false,
        "dailyq_on": false,
        "bless_on": false,
        "fischl_skip": ["Oblivion Potion"],
        "fischl_skip_set": true,    // not in files saved while the list above started empty
        "fischl_points": [String](),
        "walk_abyssal": false,
        "fish_sell": 0,
        "fish_sell_all": true,
        "fish_full_check": true,
        "fish_sell_amount": 10,
        "clip_on": false,
        "clip_min": "1,000,000,000",
        "clip_quality": "768p",
    ]

    private static let lock = NSRecursiveLock()

    private static var loaded: (Double, UInt64, [String: Any])?      // mtime, size: the file is read only when it changed

    static func load() -> [String: Any] {
        let st = RobloxLog.stat(Paths.configFile)
        lock.lock()
        if let c = loaded, c.0 == st.mtime, c.1 == st.size, st.size > 0 { lock.unlock(); return c.2 }
        lock.unlock()
        let cfg = readFile()
        lock.lock()
        loaded = (st.mtime, st.size, cfg)
        lock.unlock()
        return cfg
    }

    /// Settings from an older version: an empty Never Buy list, also in a profile, gets the default once.
    static func fillNeverBuy(_ stored: inout [String: Any]) {
        if stored["fischl_skip_set"] != nil { return }
        let fill = { (d: inout [String: Any]) in
            if let l = d["fischl_skip"] as? [Any], l.isEmpty { d["fischl_skip"] = ["Oblivion Potion"] }
        }
        fill(&stored)
        if var profiles = stored["profiles"] as? [String: Any] {
            for (name, p) in profiles {
                guard var d = p as? [String: Any] else { continue }
                fill(&d)
                profiles[name] = d
            }
            stored["profiles"] = profiles
        }
    }

    private static func readFile() -> [String: Any] {
        var cfg = defaults
        guard let data = FileManager.default.contents(atPath: Paths.configFile),
              var stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return cfg }
        fillNeverBuy(&stored)
        for (k, v) in stored {
            if let d = defaults[k] {
                if jsonKind(v) == jsonKind(d) { cfg[k] = v }
            } else {
                cfg[k] = v
            }
        }
        return cfg
    }

    /// Merge into the stored file.
    @discardableResult
    static func save(_ cfg: [String: Any]) -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        var merged = load()
        for (k, v) in cfg { merged[k] = v }
        defer { loaded = nil }                          // the next load reads the new file
        Paths.ensureAppDir()
        let tmp = Paths.configFile + ".\(ProcessInfo.processInfo.processIdentifier).tmp"
        if let data = try? JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys]) {
            FileManager.default.createFile(atPath: tmp, contents: data)
            for attempt in 0..<10 {
                do {
                    _ = try FileManager.default.replaceItemAt(URL(fileURLWithPath: Paths.configFile),
                                                              withItemAt: URL(fileURLWithPath: tmp))
                    break
                } catch {
                    if !FileManager.default.fileExists(atPath: Paths.configFile) {
                        try? FileManager.default.moveItem(atPath: tmp, toPath: Paths.configFile)
                        break
                    }
                    if attempt == 9 { break }
                    rest(0.1)
                }
            }
        }
        return merged
    }
}

/// logs.txt, trimmed past LOG_MAX; never throws.
enum Log {
    static let max = 4 << 20
    private static let lock = NSLock()
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static let LEVELS: Set<String> = ["DEBUG", "INFO", "WARN", "ERROR"]
    /// Sees every line (the run's Stats count their events here). Called outside the log's lock.
    @Locked static var hook: ((String, String) -> Void)? = nil

    static func note(_ tag: String, _ msg: String) {
        write(tag, msg)
        hook?(tag, msg)
    }

    /// "2026-11-22 20:03:12.345 WARN  fishing    catch_lost reel_clicks=53": a level leads the message, else INFO.
    static func line(_ tag: String, _ msg: String, _ now: Date = Date()) -> String {
        var level = "INFO", rest = msg
        if let sp = msg.firstIndex(of: " "), LEVELS.contains(String(msg[..<sp])) {
            level = String(msg[..<sp])
            rest = String(msg[msg.index(after: sp)...])
        } else if LEVELS.contains(msg) {
            level = msg
            rest = ""
        }
        let ms = Int(now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) * 1000)
        let pad = { (s: String, n: Int) in s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        return stamp.string(from: now) + String(format: ".%03d ", ms) + pad(level, 5) + " " + pad(tag, 10) + " " + rest.trimmed
    }

    private static func write(_ tag: String, _ msg: String) {
        lock.lock()
        defer { lock.unlock() }
        Paths.ensureAppDir()
        let path = Paths.logFile
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? NSNumber, size.intValue > max,
           let h = FileHandle(forReadingAtPath: path) {
            let total = size.uint64Value
            try? h.seek(toOffset: total - UInt64(max / 2))
            let tail = h.readDataToEndOfFile()
            try? h.close()
            var keep = tail
            if let nl = tail.firstIndex(of: 0x0A) { keep = tail[(nl + 1)...] }
            fm.createFile(atPath: path, contents: Data(keep))
        }
        let line = Log.line(tag, msg) + "\n"
        if !fm.fileExists(atPath: path) { fm.createFile(atPath: path, contents: nil) }
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        }
        #if DEBUG
        print(line, terminator: "")
        #endif
    }

    /// print() in the Python went to logs.txt as [out].
    static func out(_ msg: String) { note("out", msg.trimmed) }
}

func say(_ msg: String) { Log.out(msg) }
