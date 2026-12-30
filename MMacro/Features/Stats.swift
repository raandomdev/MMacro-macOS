import Foundation

/// Stats for everything MMacro does, counted from its log events and kept in stats.jsonl for the views (stats.py).
enum Stats {
    static let VIEWS = ["Last run", "Last hour", "Today", "Last 7 days", "Last 30 days", "All time", "Custom"]
    static let MAX_POINTS = 1_000_000_000    // no fish points balance gets near this
    static let FIXED_MAX = 12                // a misread comma never lasted this many reads
    static var BIOMES: [String] = []     // shown biome names, set by the app
    static var KNOWN = Set<String>()     // biomes the game has now: others aren't listed at 0
    static let MERCHANTS = ["Mari", "Jester", "Rin"]
    static let ITEMS = ["Biome Randomizer", "Strange Controller"]
    static var HISTORY: String { Paths.inApp("stats.jsonl") }

    typealias Counts = [String: Int]

    /// The fish points counter (blue, bottom left), or nil. Its size follows the window's height.
    static func readPoints() -> Int? {
        guard let w = Roblox.window() else { return nil }
        let c = Roblox.clientRect(w)
        let img = Screen.grab(IBox(c.x, Int(Double(c.y) + Double(c.h) * 0.88), Int(Double(c.x) + Double(c.h) * 0.21),
                                   Int(Double(c.y) + Double(c.h) * 0.935)))
        if img.isEmpty { return nil }
        return parse(Merchant.readLines(img.resized(img.width * 2, img.height * 2)))
    }

    static func parse(_ lines: [String]) -> Int? {
        let found = Re.findall("\\d{1,3}(?:[,.]\\d{3})+|\\d+", lines.joined(separator: " "))
        guard let longest = found.max(by: { $0.count < $1.count }) else { return nil }
        return Int(Re.sub("\\D", "", longest))
    }

    /// Two reads that agree, or nil.
    static func readPointsSure(gap: Double = 0.5) -> Int? {
        guard let a = readPoints() else { return nil }
        rest(gap)
        return readPoints() == a ? a : nil
    }

    private static func int(_ v: String?, _ fallback: Int = 1) -> Int { v.flatMap { Int($0) } ?? fallback }

    /// {stat: n} a log line adds.
    static func countsFor(_ tag: String, _ msg: String) -> Counts {
        var (event, rest) = split(msg)
        if ["WARN", "ERROR", "DEBUG"].contains(event) { (event, rest) = split(rest) }
        var f = [String: String]()
        for m in Re.all("(\\w+)=(?:\"([^\"]*)\"|(\\S+))", rest) {
            if let k = m[1] { f[k] = m[2] ?? m[3] ?? "" }
        }
        switch event {
        case "catch": return ["Fish caught": 1]
        case "catch_lost": return ["Fish lost": 1]
        case "sell_done": return ["Sells": 1]
        case "biome_start": return f["biome"].map { ["Biome: " + $0: 1] } ?? [:]
        case "merchant_arrived" where tag == "merchant":
            return f["name"].map { ["Seen: " + $0: 1] } ?? [:]
        case "purchase_result" where f["result"] == "good": return ["Bought: " + (f["item"] ?? "?"): int(f["amount"])]
        case "bought": return ["Bought: " + (f["item"] ?? "Lucky Potion"): int(f["n"])]
        case "crafted_notification": return ["Crafted: " + (f["item"].flatMap { $0.isEmpty ? nil : $0 } ?? "a potion"): 1]
        case "craft_result" where f["result"] == "crafted":
            return ["Crafted: " + (f["item"].flatMap { $0.isEmpty ? nil : $0 } ?? "a potion"): 1]
        case "memory_done":
            let pairs = (f["pairs"] ?? "0").components(separatedBy: "/").first
            return ["Memory Match games": 1, "Memory Match pairs": int(pairs, 0)]
        case "eden_seen": return ["Eden found": 1]
        case "clip_start": return ["Clips": 1]
        case "item_used": return f["term"].map { ["Used: " + $0.titled: 1] } ?? [:]
        case "potion_used": return f["potion"].map { ["Potion: " + $0: int(f["n"])] } ?? [:]
        case "selector_used": return ["Biome Selector uses": 1]
        case "chalice_boost": return ["Chalice offers": 1]
        case "reconnect_start": return ["Reconnects": 1]
        case "daily_claimed": return ["Daily rewards claimed": 1]
        case "run_start": return ["Runs": 1]
        default: return [:]
        }
    }

    private static func split(_ s: String) -> (String, String) {
        guard let sp = s.firstIndex(of: " ") else { return (s, "") }
        return (String(s[..<sp]), String(s[s.index(after: sp)...]))
    }

    /// One history record: when it ended, seconds it covers, its counts, and which run.
    struct Record {
        var t: Double
        var s: Double
        var c: Counts
        var run: Int?

        var json: [String: Any] {
            var d: [String: Any] = ["t": Int(t.rounded()), "s": Int(s.rounded()), "c": c]
            if let r = run { d["run"] = r }
            return d
        }

        init(t: Double, s: Double, c: Counts, run: Int?) { self.t = t; self.s = s; self.c = c; self.run = run }

        init?(_ d: [String: Any]) {
            t = (d["t"] as? NSNumber)?.doubleValue ?? 0
            s = (d["s"] as? NSNumber)?.doubleValue ?? 0
            c = ((d["c"] as? [String: Any]) ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
            run = (d["run"] as? NSNumber)?.intValue
        }
    }

    /// What a view shows: running seconds, counts, and whether the points are still being read.
    struct Summary {
        var s: Double
        var c: Counts
        var reading: Bool
    }

    /// One run. Points spent between two reads (Lucky Potions) don't lower the rate.
    final class Run {
        let start: Double
        let run = Int(wall().rounded())          // names the run in the history
        var counts = Counts()
        var end: Double?
        var last: Int?
        private var held: Int?
        private var odd = 0                       // readings about ten times off, in a row
        private var fixed = 0                     // readings corrected in a row
        var reads = 0
        private var saved: (Double, Counts)       // time and counts already in the history
        private let lock = NSLock()               // counted from every thread that logs

        init(_ now: Double) {
            start = now
            saved = (now, [:])
        }

        func event(_ tag: String, _ msg: String) { add(Stats.countsFor(tag, msg)) }

        func add(_ got: Counts) {
            if got.isEmpty { return }
            lock.lock()
            for (k, v) in got { counts[k, default: 0] += v }
            lock.unlock()
        }

        /// A new fish points reading; returns its change since the last one. Misreads are left out.
        @discardableResult
        func points(_ valueIn: Int) -> Int {
            lock.lock()
            defer { lock.unlock() }
            var value = valueIn
            reads += 1
            if value > MAX_POINTS { return 0 }              // another number read off a changed screen, even twice
            let far = { (old: Int?) -> Bool in
                guard let o = old, o != 0 else { return false }
                return !(Double(o) / 3 <= Double(value) && value <= o * 3)
            }
            let raw = String(value)
            if far(last), raw.count > 4, let l = last, let without = Int(raw.dropLast(4) + raw.suffix(3)),
               Double(l) * 0.8 <= Double(without), without <= l * 2 {
                fixed += 1
                if fixed >= FIXED_MAX {                     // it stays this high: real, but not counted
                    (last, held, odd, fixed) = (value, nil, 0, 0)
                    return 0
                }
                value = without                             // its comma read as a digit: "43,528" as 438528
            } else {
                fixed = 0
            }
            if value == held { return 0 }                   // the same misread twice is no second opinion
            if let l = last, l != 0 {
                let up = Double(value) / Double(l), down = Double(l) / Double(max(value, 1))
                if (up >= 8 && up <= 12) || (down >= 8 && down <= 12) {
                    odd += 1                                // a digit read twice or missed ("63,029" as "633,029")
                    if odd >= 3 { (last, held, odd) = (value, nil, 0) }     // it keeps showing: real, but not counted
                    return 0
                }
            }
            odd = 0
            if far(last) && (held == nil || far(held)) {
                held = value                                // a digit misread or a big buy: counted if the next agrees
                return 0
            }
            held = nil
            let change = last.map { value - $0 } ?? 0
            if change > 0 { counts["Fish points gained", default: 0] += change }
            if change < 0 { counts["Fish points spent", default: 0] -= change }
            last = value
            return change
        }

        /// What isn't in the history yet, as a history record.
        func pending(_ now: Double, wall at: Double? = nil) -> Record {
            lock.lock()
            defer { lock.unlock() }
            let (t, old) = saved
            let c = counts.compactMapValues { $0 }.reduce(into: Counts()) { out, kv in
                let d = kv.value - (old[kv.key] ?? 0)
                if d > 0 { out[kv.key] = d }
            }
            return Record(t: at ?? wall(), s: now - t, c: c, run: run)
        }

        @discardableResult
        func save(_ now: Double, path: String = Stats.HISTORY) -> Record? {
            let rec = pending(now)
            if rec.s.rounded() <= 0 { return nil }
            guard let data = try? JSONSerialization.data(withJSONObject: rec.json, options: [.sortedKeys]) else { return nil }
            Paths.ensureAppDir()
            let fm = FileManager.default
            if !fm.fileExists(atPath: path) { fm.createFile(atPath: path, contents: nil) }
            guard let h = FileHandle(forWritingAtPath: path) else { return nil }
            h.seekToEndOfFile()
            h.write(data + Data("\n".utf8))
            try? h.close()
            lock.lock()
            saved = (now, counts)
            lock.unlock()
            return rec
        }

        func summary(_ now: Double) -> Summary {
            lock.lock()
            defer { lock.unlock() }
            return Summary(s: Double(Int((end ?? now) - start)), c: counts, reading: reads < 2)
        }
    }

    private static var loaded: (String, UInt64, Double, [Record])?    // path, size, mtime: the window redraws often
    private static let loadLock = NSLock()

    /// The history, read again only when the file has changed.
    static func load(_ path: String = HISTORY) -> [Record] {
        let st = RobloxLog.stat(path)
        loadLock.lock()
        defer { loadLock.unlock() }
        if let c = loaded, c.0 == path, c.1 == st.size, c.2 == st.mtime { return c.3 }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let records: [Record] = text.split(separator: "\n").compactMap { row in
            guard let d = try? JSONSerialization.jsonObject(with: Data(row.utf8)) as? [String: Any] else { return nil }
            return Record(d)
        }
        loaded = (path, st.size, st.mtime, records)
        return records
    }

    /// The records of the newest run in the history.
    static func lastRun(_ records: [Record]) -> [Record] {
        guard let newest = records.compactMap({ $0.run }).max() else { return [] }
        return records.filter { $0.run == newest }
    }

    /// (from, to) epoch seconds for a view; nil for "Last run".
    static func span(_ view: String, now nowIn: Double? = nil, custom: (Double, Double)? = nil) -> (Double, Double)? {
        let now = nowIn ?? wall()
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        switch view {
        case "Last hour": return (now - 3600, now)
        case "Today": return (day, now)
        case "Last 7 days": return (now - 7 * 86400, now)
        case "Last 30 days": return (now - 30 * 86400, now)
        case "All time": return (0, now)
        case "Custom": return custom
        default: return nil
        }
    }

    /// Counts and running time of the records ending in [since, until].
    /// A record covering more than the span counts in proportion: a 90 min record is 2/3 inside "Last hour".
    static func total(_ records: [Record], _ since: Double, _ until: Double) -> Summary {
        var c = [String: Double](), secs = 0.0
        for r in records {
            let t = r.t, s = max(r.s, 0)
            let inside = min(t, until) - max(t - s, since)
            if s > 0 ? inside <= 0 : !(since <= t && t <= until) { continue }
            let part = s > 0 ? inside / s : 1.0
            secs += s * part
            for (k, v) in r.c { c[k, default: 0] += Double(v) * part }
        }
        let counts = c.reduce(into: Counts()) { out, kv in
            let n = Int(kv.value.rounded())
            if n != 0 { out[kv.key] = n }
        }
        return Summary(s: secs.rounded(), c: counts, reading: false)
    }

    /// Fish points readings a log line carries (the sell step reads them before and after selling).
    static func readingsFor(_ tag: String, _ msg: String) -> [Int] {
        let (event, rest) = split(msg)
        if event != "sell_points" { return [] }
        var f = [String: String]()
        for m in Re.all("(\\w+)=(?:\"([^\"]*)\"|(\\S+))", rest) { if let k = m[1] { f[k] = m[3] ?? m[2] } }
        return ["before", "after"].compactMap { f[$0].flatMap(Double.init).map { Int($0) } }
    }

    /// Two days (both whole) as epoch seconds, or nil if To is before From.
    static func customSpan(_ a: Date, _ b: Date) -> (Double, Double)? {
        let cal = Calendar.current
        let start = cal.startOfDay(for: a)
        guard let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: b)), end > start else { return nil }
        return (start.timeIntervalSince1970, end.timeIntervalSince1970)
    }

    /// The stats as one log line.
    static func line(_ d: Summary) -> String {
        let hours = max(d.s, 1) / 3600
        var keys = [String]()
        for name in d.c.keys.sorted() {
            let k = Re.sub("\\W+", "_", name).trimmingCharacters(in: CharacterSet(charactersIn: "_")).lowercased()
            keys.append("\(k)=\(d.c[name] ?? 0)")
        }
        let fish = Double(d.c["Fish caught"] ?? 0) / hours, points = Double(d.c["Fish points gained"] ?? 0) / hours
        let head = String(format: "run_s=%d fish_per_h=%.1f points_per_h=%d ", Int(d.s), fish, Int(points))
        return head + keys.joined(separator: " ")
    }

    /// (name, count) for every fixed name (0 if none yet), then any other name seen, most first.
    private static func rows(_ c: Counts, _ prefix: String, _ fixed: [String] = []) -> [(String, Int)] {
        let base = fixed.map { ($0, c[prefix + $0] ?? 0) }
        var extra = [(String, Int)]()
        for (key, n) in c where key.hasPrefix(prefix) {
            let name = String(key.dropFirst(prefix.count))
            if !fixed.contains(name) { extra.append((name, n)) }
        }
        extra.sort { a, b in a.1 != b.1 ? a.1 > b.1 : a.0 < b.0 }
        return base + extra
    }

    struct Section {
        let title: String
        let rows: [(String, String)]
        let wide: Bool
    }

    static func number(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v.rounded())) ?? "\(Int(v.rounded()))"
    }

    /// (tiles, sections) for the window: big numbers on top, then sections. Every biome, merchant and item is
    /// listed, at 0 until it happens; lists that depend on the run (potions, buys, crafts) say None.
    static func layout(_ d: Summary) -> ([(String, String)], [Section]) {
        let c = d.c, secs = Int(d.s)
        let hours = max(d.s, 1) / 3600
        let n = { (v: Int) in number(Double(v)) }
        let fish = Double(c["Fish caught"] ?? 0)
        let points = d.reading && (c["Fish points gained"] ?? 0) == 0
            ? "reading..." : number(Double(c["Fish points gained"] ?? 0) / hours)
        let tiles = [("Fish caught", n(c["Fish caught"] ?? 0)), ("Fish / hour", String(format: "%.1f", fish / hours)),
                     ("Fish points / hour", points), ("Running", String(format: "%dh %02dm", secs / 3600, secs % 3600 / 60))]
        let shown = { (rows: [(String, Int)]) -> [(String, String)] in rows.isEmpty ? [("None", "")] : rows.map { ($0.0, n($0.1)) } }
        let fishing = ["Fish lost", "Sells", "Fish points gained", "Fish points spent"].map { ($0, c[$0] ?? 0) }
        let items = rows(c, "Used: ", ITEMS) + [("Biome Selector", c["Biome Selector uses"] ?? 0)]
        let other = [("Eden found", "Eden found"), ("Clips", "Clips"), ("Chalice offers", "Chalice offers"),
                     ("Daily rewards", "Daily rewards claimed"),
                     ("Reconnects", "Reconnects"), ("Runs", "Runs")].map { ($0.0, c[$0.1] ?? 0) }
        let sections = [
            Section(title: "Fishing", rows: shown(fishing), wide: false),
            Section(title: "Merchants", rows: shown(rows(c, "Seen: ", MERCHANTS)), wide: false),
            Section(title: "Biomes", rows: shown(rows(c, "Biome: ", BIOMES).filter { KNOWN.isEmpty || KNOWN.contains($0.0) }),
                    wide: true),
            Section(title: "Items used", rows: shown(items), wide: false),
            Section(title: "Potions used", rows: shown(rows(c, "Potion: ")), wide: false),
            Section(title: "Bought", rows: shown(rows(c, "Bought: ")), wide: false),
            Section(title: "Crafted", rows: shown(rows(c, "Crafted: ")), wide: false),
            Section(title: "Memory Match", rows: shown([("Played", c["Memory Match games"] ?? 0),
                                                       ("Pairs", c["Memory Match pairs"] ?? 0)]), wide: false),
            Section(title: "Other", rows: shown(other), wide: false),
        ]
        return (tiles, sections)
    }
}

// MARK: - biome history (history.jsonl)

extension Stats {
    struct Seen { let at: Double; let biome: String }

    private static var seenCache: (UInt64, Double, [Seen])?
    private static let seenLock = NSLock()

    /// Every biome start MMacro logged, oldest first; read again only when the file changes.
    static func history() -> [Seen] {
        let path = Paths.historyFile, st = RobloxLog.stat(path)
        seenLock.lock()
        defer { seenLock.unlock() }
        if let c = seenCache, c.0 == st.size, c.1 == st.mtime { return c.2 }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let rows: [Seen] = text.split(separator: "\n").compactMap { row in
            guard let d = try? JSONSerialization.jsonObject(with: Data(row.utf8)) as? [String: Any],
                  let b = d["biome"] as? String else { return nil }
            return Seen(at: (d["ts"] as? NSNumber)?.doubleValue ?? 0, biome: b.uppercased())
        }
        seenCache = (st.size, st.mtime, rows)
        return rows
    }

    /// (seen with counts, most first; not seen yet; seen least) over the biomes the game has now.
    static func seenSummary() -> ([(String, Int)], [String], [(String, Int)]) {
        var counts = [String: Int]()
        for s in history() { counts[Discord.baseBiome(s.biome), default: 0] += 1 }
        let known = Discord.BIOME_COLOURS.map { $0.0 }.filter { !Discord.HALLOWEEN.contains($0) && $0 != "NORMAL" }
        let seen = counts.filter { $0.key != "NORMAL" }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { ($0.key, $0.value) }
        let notYet = known.filter { counts[$0] == nil }
        let least = seen.reversed().prefix(5).map { $0 }
        return (seen, notYet, least)
    }
}
