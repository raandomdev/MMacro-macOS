import AppKit

/// Imported AHK fishing paths (FishSol / plain AHK .ahk -> fishing_paths.json) walked by the Fisher
/// (fishing_paths.py, import_fishsol.py, import_ahk.py).
///
/// Walk shapes (fishing_paths.json is re-read on every walk, nothing is cached):
///   continuous  spawn -> shop (sell) -> spot: the usual toSpot with the imported routes
///   from_spot   reset, fish walk + spot -> shop, sell, then the back walk (or reset + fish walk)
///   from_spawn  reset, spawn -> shop, sell, then the back walk (or reset + fish walk)
///   fish_only   reset, fish walk, no selling
enum FishingPaths {
    /// One raw timed key event, as stored in fishing_paths.json: {"t", "type": "key_down"|"key_up", "key"}.
    struct Event {
        var t: Double
        var down: Bool
        var key: String
        var json: [String: Any] { ["t": t, "type": down ? "key_down" : "key_up", "key": key] }
        init(_ t: Double, _ down: Bool, _ key: String) { (self.t, self.down, self.key) = (t, down, key) }
        init?(_ any: Any) {
            guard let d = any as? [String: Any], let type = d["type"] as? String,
                  type == "key_down" || type == "key_up" else { return nil }
            t = (d["t"] as? NSNumber)?.doubleValue ?? 0
            down = type == "key_down"
            key = (d["key"] as? String ?? "").lowercased()
        }
    }

    /// A sell route from a plain AHK file.
    struct SellPath {
        var name: String
        var toSell: [Event]
        var toFish: [Event]?
        var fromSpot = false
        var json: [String: Any] {
            var d: [String: Any] = ["name": name, "walk_to_sell": toSell.map { $0.json },
                                    "walk_to_fish": toFish.map { $0.map { $0.json } } ?? NSNull()]
            if fromSpot { d["from_spot"] = true }
            return d
        }
    }

    enum ImportError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    static var file: String { Paths.inApp("fishing_paths.json") }

    // MARK: - FishSol / AHK key lines

    private static func re(_ p: String, _ opts: NSRegularExpression.Options = [.caseInsensitive]) -> NSRegularExpression {
        // patterns are constants: a bad one is a programming error
        try! NSRegularExpression(pattern: p, options: opts)
    }

    private static let DOWN = re(#"Send\s*,?\s*\{\s*%?(\w+)%?\s+down\s*\}"#)
    private static let UP = re(#"Send\s*,?\s*\{\s*%?(\w+)%?\s+up\s*\}"#)
    private static let SLEEP = re(#"^\s*Sleep\s*,?\s*(\d+)"#)
    private static let MODE_IF = re(#"if\s*\(\s*pathingMode\s*=\s*"([^"]+)""#)
    private static let MODE_SET = re(#"pathingMode\s*:=\s*"([^"]+)""#, [])
    private static let STOP_SELL = re(#"while\s*\(\s*loopCount"#)          // start of the shop-click loop
    private static let NEXT_BRANCH = re(#"else\s+if\s*\(\s*pathingMode"#)   // start of the next branch
    // markers are the word alone on the line, so "; shop to fish location" is not one
    // one run of spaces and = at a time: several in a row take minutes on a long made-up line
    static let SELL_MARK = re(#"^\s*;+[\s=]*sell[\s=]*$"#)
    static let FISH_MARK = re(#"^\s*;+[\s=]*fish[\s=]*$"#)
    static let SHOP_MARK = re(#"^\s*;+[\s=]*shop[\s=]*$"#)
    static let PATH_MARK = re(#"^\s*;+[\s=]*path\b[:\s=]*(.*)$"#)

    private static func first(_ r: NSRegularExpression, _ s: String, anchored: Bool = false) -> [String]? {
        let ns = s as NSString
        guard let m = r.firstMatch(in: s, options: anchored ? [.anchored] : [], range: NSRange(location: 0, length: ns.length))
        else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    static func matches(_ r: NSRegularExpression, _ s: String) -> Bool { first(r, s, anchored: true) != nil }
    private static func found(_ r: NSRegularExpression, _ s: String) -> Bool { first(r, s) != nil }

    /// %keyA% -> a, keySpace/space -> space. FishSol key<X> vars default to WASD.
    private static func normKey(_ raw: String) -> String {
        var k = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if k.hasPrefix("key") && k.count > 3 { k = String(k.dropFirst(3)) }
        if k == "spc" || k == "spacebar" { k = "space" }
        return k
    }

    /// Send down/up + Sleep as raw timed events, simultaneous holds kept. The clock starts at the first
    /// key press (leading camera-setup sleeps don't count); stops early at a `stop` line.
    static func events(_ lines: [Substring], stop: NSRegularExpression? = nil) -> [Event] {
        var out = [Event](), t = 0.0, started = false
        var held = Set<String>()
        func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        for line in lines {
            let s = line.trimmingCharacters(in: .whitespaces)
            if let stop = stop, started, found(stop, s) { break }
            if let m = first(DOWN, s) {
                let key = normKey(m[1])
                out.append(Event(r3(t), true, key))
                held.insert(key)
                started = true
                continue
            }
            if let m = first(UP, s) {
                if started {
                    let key = normKey(m[1])
                    out.append(Event(r3(t), false, key))
                    held.remove(key)
                }
                continue
            }
            if started, let m = first(SLEEP, s, anchored: true), let ms = Double(m[1]) { t += ms / 1000 }
        }
        for key in held.sorted() { out.append(Event(r3(t), false, key)) }     // release what's still held
        return out
    }

    // MARK: - FishSol

    private static func branchMode(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("non") && n.contains("vip") { return "nonvip" }
        return n.contains("abyssal") ? "abyssal" : "vip"
    }

    /// The file's active pathing mode: nonvip | abyssal | vip (default vip).
    private static func pathingMode(_ text: String) -> String { branchMode(first(MODE_SET, text)?[1] ?? "Vip Pathing") }

    /// Lines inside `name() { ... }`, matched by brace counting.
    private static func funcBody(_ text: String, _ name: String) -> [Substring] {
        guard let r = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: name) + #"\s*\(\)\s*\{"#),
              let m = r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let open = Range(m.range, in: text) else { return [] }
        var depth = 1, i = open.upperBound
        while i < text.endIndex && depth > 0 {
            let c = text[i]
            if c == "{" { depth += 1 } else if c == "}" { depth -= 1 }
            i = text.index(after: i)
        }
        let end = depth == 0 ? text.index(before: i) : i
        return text[open.upperBound..<end].split(separator: "\n", omittingEmptySubsequences: false)
    }

    // One Auto-Sell block per resolution, in a DoMouseMove* subroutine; they differ, so take the screen's.
    private static let RES_LABEL = ["1080p": "DoMouseMove", "1440p": "DoMouseMove2", "1366x768": "DoMouseMove3"]
    private static let DEFAULT_RES = "1440p"

    /// FishSol's resolution for the main screen (points), so the right DoMouseMove* block is read.
    static func detectRes() -> String {
        guard let s = NSScreen.screens.first?.frame.size else { return DEFAULT_RES }
        let (w, h) = (Int(s.width), Int(s.height))
        if (w, h) == (1366, 768) { return "1366x768" }
        if h >= 1440 { return "1440p" }
        if h >= 1080 { return "1080p" }
        return DEFAULT_RES
    }

    private static func resStart(_ lines: [Substring], _ res: String) -> Int {
        let label = (RES_LABEL[res] ?? RES_LABEL[DEFAULT_RES]!) + ":"
        return lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == label } ?? 0
    }

    /// Index of the line just inside the Auto-Sell branch for `mode`, from line `start` on.
    private static func autosellBranch(_ lines: [Substring], _ mode: String, _ start: Int) -> Int? {
        guard start < lines.count, let marker = (start..<lines.count).first(where: { lines[$0].contains("Auto-Sell Pathing") })
        else { return nil }
        for i in marker..<min(marker + 300, lines.count) {
            if let m = first(MODE_IF, String(lines[i])), branchMode(m[1]) == mode { return i + 1 }
        }
        return nil
    }

    private static func slice(_ lines: [Substring], _ from: Int, _ n: Int) -> [Substring] {
        from >= lines.count ? [] : Array(lines[from..<min(from + n, lines.count)])
    }

    /// Walk TO the shop: the branch's moves up to the shop-selling `while (loopCount...)`.
    private static func autosellWalk(_ lines: [Substring], _ mode: String, _ start: Int) -> [Event] {
        guard let b = autosellBranch(lines, mode, start) else { return [] }
        return events(slice(lines, b, 140), stop: STOP_SELL)
    }

    /// Walk BACK from the shop to the spot: the branch's moves after the sell while-loop's body.
    private static func autosellReturn(_ lines: [Substring], _ mode: String, _ start: Int) -> [Event] {
        guard let b = autosellBranch(lines, mode, start),
              let wi = (b..<min(b + 140, lines.count)).first(where: { found(STOP_SELL, String(lines[$0])) }) else { return [] }
        // AHK may put `{` on the next line: find it before counting
        guard let ob = (wi..<min(wi + 4, lines.count)).first(where: { lines[$0].contains("{") }) else {
            return events(slice(lines, wi + 1, 40), stop: NEXT_BRANCH)     // braceless single-line body
        }
        func net(_ s: Substring) -> Int { s.filter { $0 == "{" }.count - s.filter { $0 == "}" }.count }
        var depth = net(lines[ob]), j = ob + 1
        while j < lines.count && depth > 0 {
            depth += net(lines[j])
            j += 1
        }
        return events(slice(lines, j, 40), stop: NEXT_BRANCH)
    }

    private static func walkToFish(_ text: String, _ lines: [Substring], _ mode: String, _ start: Int) -> [Event] {
        let walk = autosellReturn(lines, mode, start)
        if !walk.isEmpty { return walk }
        let fn = ["nonvip": "RunSnowmanPathingNonVip", "abyssal": "RunSnowmanPathingAbyssal"][mode] ?? "RunSnowmanPathingVip"
        let body = funcBody(text, fn)
        return events(body.isEmpty ? funcBody(text, "RunSnowmanPathingVip") : body)
    }

    private static func downs(_ ev: [Event]?) -> Int { (ev ?? []).filter { $0.down }.count }

    /// FishSol's Auto-Sell block -> both walks (spawn -> shop, then shop -> spot), written as fishing_paths.json.
    static func importFishSol(_ text: String, name: String, res resIn: String? = nil) throws -> (fish: Int, sell: Int, notes: [String]) {
        let res = resIn ?? detectRes()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.hasSuffix("\r") ? $0.dropLast() : $0 }
        let mode = pathingMode(text), start = resStart(lines, res)
        let sell = autosellWalk(lines, mode, start)
        let fish = walkToFish(text, lines, mode, start)
        if sell.isEmpty { throw ImportError.message("No Auto-Sell Pathing walk found. Is this a FishSol 1.9.5 .ahk?") }
        let data: [String: Any] = [
            "_comment": "Imported from \(name) (mode=\(mode), res=\(res)). walk_to_fish = FishSol's post-sell RETURN walk "
                + "(shop->fishing spot); walk_to_sell_fish = walk to the shop. Raw timed key events; mouse/camera not "
                + "replayed. Used from the next walk to the spot.",
            "walk_to_fish": fish.map { $0.json },
            "walk_to_sell_fish": sell.map { $0.json },
            "continuous_path": true,
        ]
        try save(data)
        let (f, s) = (downs(fish), downs(sell))
        return (f, s, ["Pathing mode: \(mode) (res \(res)).", "walk_to_sell: \(s) key presses (spawn->shop).",
                       f > 0 ? "walk_to_fish: \(f) key presses (post-sell return walk)."
                           : "walk_to_fish: none found - bot uses its built-in fishing walk."])
    }

    // MARK: - Plain AHK

    static let PATH_KEYS: Set<String> = ["walk_to_fish", "walk_to_fish_steps", "walk_to_sell_fish", "walk_to_sell_fish_steps",
                                         "sell_paths", "sell_from_spot", "continuous_path"]

    /// (name, lines) at ; PATH markers, comment lines dropped except the ; SELL / ; FISH / ; SHOP markers.
    private static func sections(_ text: String) -> [(String, [Substring])] {
        var out: [(String, [Substring])] = [("", [])]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            let s = String(line)
            if let m = first(PATH_MARK, s, anchored: true) {
                out.append((m[1].trimmingCharacters(in: CharacterSet(charactersIn: "= \t")), []))
                continue
            }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix(";")
                && !matches(SELL_MARK, s) && !matches(FISH_MARK, s) && !matches(SHOP_MARK, s) { continue }
            out[out.count - 1].1.append(line)
        }
        return out.filter { $0.1.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    private static func split(_ lines: [Substring], _ mark: NSRegularExpression) -> ([Substring], [Substring])? {
        guard let i = lines.firstIndex(where: { matches(mark, String($0)) }) else { return nil }
        return (Array(lines[..<i]), Array(lines[(i + 1)...]))
    }

    /// .ahk text -> the fish walk, sell routes and notes (import_ahk.parse).
    static func parse(_ text: String) -> (fish: [Event]?, sellPaths: [SellPath], notes: [String]) {
        var notes = [String](), fish: [Event]?, paths = [SellPath]()
        func nextName(_ name: String) -> String { name.isEmpty ? "Shop \(paths.count + 1)" : name }
        for (idx, (name, lines)) in sections(text).enumerated() {
            let label = name.isEmpty ? "path \(idx + 1)" : name
            let kind = name.trimmingCharacters(in: .whitespaces).lowercased()
            let isFish = kind.hasPrefix("fish"), isShop = kind.hasPrefix("shop") || kind.hasPrefix("sell")

            // ; SHOP ... ; FISH: sell first (spawn -> shop), then shop -> spot. Moves before ; SHOP = a fish walk.
            if let (pre, rest) = split(lines, SHOP_MARK) {
                let (toShopLines, backLines) = split(rest, FISH_MARK) ?? (rest, [])
                let toShop = events(toShopLines), back = events(backLines), preEv = events(pre)
                if !preEv.isEmpty && fish == nil { fish = preEv }
                if !toShop.isEmpty {
                    paths.append(SellPath(name: nextName(name), toSell: toShop, toFish: back.isEmpty ? nil : back))
                } else {
                    notes.append("'\(label)': no movement after its ; SHOP marker - skipped.")
                }
                continue
            }
            // continuous: ; FISH splits spawn -> spot from the spot -> shop sell route
            if let (pre, post) = split(lines, FISH_MARK) {
                let ev = events(pre)
                if !ev.isEmpty {
                    if fish == nil { fish = ev } else { notes.append("'\(label)': a Fish walk was already found - its spawn walk is skipped.") }
                }
                let (before, after) = split(post, SELL_MARK) ?? (post, [])
                let toShop = events(before), back = events(after)
                if !toShop.isEmpty {
                    paths.append(SellPath(name: nextName(name), toSell: toShop, toFish: back.isEmpty ? nil : back, fromSpot: true))
                } else if ev.isEmpty {
                    notes.append("'\(label)': no Send/Sleep movement found - skipped.")
                }
                continue
            }
            let sellSplit = split(lines, SELL_MARK)
            if isFish || (sellSplit == nil && !isShop) {
                let ev = events(lines)                   // a stray ; SELL in a fish section is ignored
                if ev.isEmpty {
                    notes.append("'\(label)': no Send/Sleep movement found - skipped.")
                } else if fish == nil {
                    fish = ev
                } else {
                    notes.append(isFish ? "'\(label)': a Fish walk was already found - section skipped."
                        : "'\(label)': second section without a ; SELL marker - only one fish walk is used, section skipped.")
                }
                continue
            }
            // sell route: a ; PATH Shop section (sells at the end or its ; SELL line), or any section with ; SELL
            let (before, after) = sellSplit ?? (lines, [])
            let toShop = events(before), back = events(after)
            if toShop.isEmpty {
                notes.append("'\(label)': no movement to walk to the shop - skipped.")
                continue
            }
            paths.append(SellPath(name: nextName(name), toSell: toShop, toFish: back.isEmpty ? nil : back))
        }
        return (fish, paths, notes)
    }

    /// A plain .ahk merged into fishing_paths.json (the previous import's walk keys dropped, others kept).
    static func importAHK(_ text: String, name: String) throws -> (fish: Int, sell: Int, paths: [String], notes: [String]) {
        var (fish, sellPaths, notes) = parse(text)
        if fish == nil, let back = sellPaths.first?.toFish {
            fish = back
            notes.append("No fish-walk section; using the first sell route's return leg as the walk to the fishing spot.")
        }
        if fish == nil && sellPaths.isEmpty {
            throw ImportError.message("No walkable movement found (no Send {key Down}/Sleep lines).")
        }
        var data = load().filter { !PATH_KEYS.contains($0.key) }
        if let f = fish { data["walk_to_fish"] = f.map { $0.json } }
        if let p = sellPaths.first {
            data["walk_to_sell_fish"] = p.toSell.map { $0.json }
            data["sell_paths"] = sellPaths.map { $0.json }
            data["sell_from_spot"] = p.fromSpot
        }
        data["_comment"] = "Imported from \(name) (plain AHK). \(sellPaths.count) sell path(s). Raw timed key events; "
            + "mouse/camera not replayed. Used from the next walk to the spot."
        try save(data)
        return (downs(fish), downs(sellPaths.first?.toSell), sellPaths.map { $0.name }, notes)
    }

    // MARK: - fishing_paths.json

    static func load() -> [String: Any] {
        guard let d = FileManager.default.contents(atPath: file),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return obj
    }

    private static func save(_ data: [String: Any]) throws {
        Paths.ensureAppDir()
        let out = try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: file), options: .atomic)
    }

    /// A hand-written `<walk>_steps` list [{"key", "hold", "gap"=0.075}] -> events, one key at a time.
    private static func steps(_ list: [Any]) -> [Event] {
        var out = [Event](), t = 0.0
        for case let s as [String: Any] in list {
            let key = "\(s["key"] ?? "")".trimmingCharacters(in: .whitespaces).lowercased()
            guard let hold = (s["hold"] as? NSNumber)?.doubleValue ?? Double("\(s["hold"] ?? 0)") else { continue }
            let gap = min(10, max(0, (s["gap"] as? NSNumber)?.doubleValue ?? 0.075))
            if key.isEmpty { continue }
            out += [Event(t, true, key), Event(t + max(0, hold), false, key)]
            t += max(0, hold) + gap
        }
        return out
    }

    /// `<base>_steps` (expanded) wins over the raw `<base>` events. nil if absent.
    private static func raw(_ data: [String: Any], _ base: String) -> [Event]? {
        if let list = data[base + "_steps"] as? [Any] {
            let ev = steps(list)
            if !ev.isEmpty { return ev }
        }
        return (data[base] as? [Any]).map { $0.compactMap(Event.init) }
    }

    /// Events -> a Fisher route. Keys Input can't send drop; it starts at the first key (no standing still).
    static func route(_ events: [Event]?) -> Fishing.Route? {
        var out: Fishing.Route = (events ?? []).compactMap { e in
            let key = e.key == "space" ? " " : e.key
            return Input.VK[key] == nil ? nil : (e.t, e.down ? "down" : "up", key)
        }
        guard let t0 = out.map({ $0.0 }).min() else { return nil }
        out = out.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map { ($0.element.0 - t0, $0.element.1, $0.element.2) }
        return out
    }

    struct Plan {
        var continuous: Bool
        var fish: Fishing.Route?
        var sell: Fishing.Route?
        var back: Fishing.Route?
        var fromSpot: Bool

        var shape: String? {
            guard fish != nil else { return nil }
            if continuous { return "continuous" }
            if sell != nil { return fromSpot ? "from_spot" : "from_spawn" }
            return "fish_only"
        }
    }

    /// fishing_paths.json as routes, or nil (no import). A walk the file lacks stays nil.
    static func walks() -> Plan? {
        guard FileManager.default.fileExists(atPath: file) else { return nil }
        let data = load()
        if data.isEmpty { return nil }
        let fish = route(raw(data, "walk_to_fish")), sell = route(raw(data, "walk_to_sell_fish"))
        let first = (data["sell_paths"] as? [Any])?.compactMap { $0 as? [String: Any] }.first
        let back = route((first?["walk_to_fish"] as? [Any])?.compactMap(Event.init))
        if fish == nil && sell == nil { return nil }
        let fromSpot = data["sell_from_spot"] as? Bool ?? false
        // older files: infer from shape (FishSol has no sell_paths)
        let continuous = data["continuous_path"] as? Bool ?? (data["sell_paths"] == nil && !fromSpot)
        return Plan(continuous: continuous && fish != nil && sell != nil, fish: fish, sell: sell, back: back, fromSpot: fromSpot)
    }

    /// Route b straight after route a.
    static func splice(_ a: Fishing.Route, _ b: Fishing.Route) -> Fishing.Route {
        let end = a.last?.0 ?? 0
        return a + b.map { ($0.0 + end, $0.1, $0.2) }
    }

    // MARK: - Import / status for the UI

    struct Status {
        var loaded = false
        var shape: String?
        var fishSteps = 0, sellSteps = 0
        var fishDur = 0.0, sellDur = 0.0
        var paths = [String]()
        var fishFrom = "", sellFrom = ""
        var comment = ""
        var error: String?
    }

    static func status() -> Status {
        guard FileManager.default.fileExists(atPath: file) else { return Status() }
        let d = load()
        if d.isEmpty { return Status(error: "fishing_paths.json could not be read") }
        let fish = raw(d, "walk_to_fish"), sell = raw(d, "walk_to_sell_fish")
        return Status(loaded: true, shape: walks()?.shape, fishSteps: downs(fish), sellSteps: downs(sell),
                      fishDur: round1(fish), sellDur: round1(sell),
                      paths: (d["sell_paths"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["name"] as? String },
                      fishFrom: d["fish_from"] as? String ?? (fish != nil ? "imported" : ""),
                      sellFrom: d["sell_from"] as? String ?? (sell != nil ? "imported" : ""),
                      comment: d["_comment"] as? String ?? "")
    }

    private static func round1(_ e: [Event]?) -> Double { (((e ?? []).map { $0.t }.max() ?? 0) * 10).rounded() / 10 }

    /// FishSol scripts (they set pathingMode) go through the FishSol importer, anything else is plain AHK.
    /// ; PATH routes appended after FishSol's code become its sell_paths.
    private static func importOne(_ text: String, name: String) throws -> (kind: String, fish: Int, sell: Int, paths: [String], notes: [String]) {
        if !text.contains("pathingMode") {
            let r = try importAHK(text, name: name)
            return ("plain AHK", r.fish, r.sell, r.paths, r.notes)
        }
        let r = try importFishSol(text, name: name)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var attached = [SellPath]()
        if let start = lines.firstIndex(where: { matches(PATH_MARK, String($0)) }) {
            attached = parse(lines[start...].joined(separator: "\n")).sellPaths
        }
        if let p = attached.first {
            // the attached route replaces FishSol's sell walk; continuous would ignore it
            var data = load()
            data["sell_paths"] = attached.map { $0.json }
            data["sell_from_spot"] = p.fromSpot
            data["walk_to_sell_fish"] = p.toSell.map { $0.json }
            data["continuous_path"] = false
            try save(data)
        }
        return ("FishSol", r.fish, r.sell, attached.map { $0.name }, r.notes)
    }

    private static func read(_ url: URL) throws -> String {
        let d = try Data(contentsOf: url)
        return String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
    }

    /// Import each .ahk in turn (a later file replaces an earlier one's walks). (all ok, message, notes)
    static func importFiles(_ urls: [URL]) -> (ok: Bool, msg: String, notes: [String]) {
        var parts = [String](), notes = [String](), ok = !urls.isEmpty
        for url in urls {
            do {
                let r = try importOne(try read(url), name: url.lastPathComponent)
                parts.append("\(url.lastPathComponent): \(r.kind), fish \(r.fish) steps, sell \(r.sell) steps")
                notes += r.notes
                Log.note("fishing", "path_import file=\"\(url.lastPathComponent)\" kind=\"\(r.kind)\" fish=\(r.fish) sell=\(r.sell)")
            } catch {
                ok = false
                parts.append("\(url.lastPathComponent): failed: \(error.localizedDescription)")
                Log.note("fishing", "WARN path_import_failed file=\"\(url.lastPathComponent)\" why=\"\(error.localizedDescription)\"")
            }
        }
        return (ok, parts.isEmpty ? "No file selected." : parts.joined(separator: "; "), notes)
    }

    static let FISH_KEYS = ["walk_to_fish", "walk_to_fish_steps"]
    static let SELL_KEYS = ["walk_to_sell_fish", "walk_to_sell_fish_steps", "sell_paths", "sell_from_spot", "continuous_path"]

    private static func keys(_ part: String) -> ([String], String) {
        part == "fish" ? (FISH_KEYS, "fish_from") : (SELL_KEYS, "sell_from")
    }

    /// Write the walks, or remove the file once neither is left (the built-in walks again).
    private static func saveParts(_ data: [String: Any]) throws {
        var data = data
        let walkKeys = FISH_KEYS + SELL_KEYS.prefix(3)
        if walkKeys.contains(where: { k in
            guard let v = data[k] else { return false }
            return !((v as? [Any])?.isEmpty ?? (v is NSNull))
        }) {
            data["continuous_path"] = false          // two separate walks: never spliced as one FishSol take
            try save(data)
        } else {
            try? FileManager.default.removeItem(atPath: file)
        }
    }

    /// One walk from its own .ahk, the other kept: "fish" = spawn -> spot; "sell" = spawn -> shop (sold at its
    /// end or a ; SELL line, the moves after walk back). A FishSol script is a sell path (spawn -> shop -> spot).
    static func importPart(_ url: URL, _ part: String) -> (ok: Bool, msg: String, notes: [String]) {
        let (ks, tag) = keys(part), name = url.lastPathComponent
        do {
            var text = try read(url)
            let fishsol = text.contains("pathingMode")
            if fishsol && part == "fish" {
                throw ImportError.message("A FishSol script walks spawn -> shop -> spot: import it as the sell path")
            }
            let marks = [PATH_MARK, SHOP_MARK, FISH_MARK]
            if part == "sell" && !fishsol
                && !text.split(separator: "\n").contains(where: { l in marks.contains { matches($0, String(l)) } }) {
                text = "; PATH Shop\n" + text            // a bare walk is the walk to the shop
            }
            let old = load(), had = FileManager.default.fileExists(atPath: file)
            var new: [String: Any], r: (kind: String, fish: Int, sell: Int, paths: [String], notes: [String])
            do {
                defer {                                  // importOne writes the whole file: put the old one back
                    if had { try? save(old) } else { try? FileManager.default.removeItem(atPath: file) }
                }
                if !had { try save([:]) }
                r = try importOne(text, name: name)
                new = load()
            }
            if fishsol {                                 // its fish walk is the shop -> spot leg of the sell path
                new["sell_paths"] = [["name": "FishSol", "walk_to_sell": new["walk_to_sell_fish"] ?? NSNull(),
                                      "walk_to_fish": new["walk_to_fish"] ?? NSNull()]]
                new["sell_from_spot"] = false
            }
            guard let walk = new[ks[0]] as? [Any], !walk.isEmpty else {
                throw ImportError.message("No \(part) walk in \(name) (no Send {key Down} / Sleep lines)")
            }
            var data = old.filter { !ks.contains($0.key) }
            for k in ks { if let v = new[k] { data[k] = v } }
            data[tag] = name
            data["_comment"] = nil
            try saveParts(data)
            let n = walk.compactMap(Event.init).filter { $0.down }.count
            Log.note("fishing", "path_import part=\(part) file=\"\(name)\" presses=\(n)")
            return (true, "\(part.capitalized) path: \(name), \(n) key press\(n == 1 ? "" : "es")", r.notes)
        } catch {
            return (false, "\(part.capitalized) path: \(name) failed: \(error.localizedDescription)", [])
        }
    }

    static func clearPart(_ part: String) {
        let (ks, tag) = keys(part)
        try? saveParts(load().filter { !ks.contains($0.key) && $0.key != tag })
        Log.note("fishing", "path_cleared part=\(part)")
    }

    static func clearAll() {
        try? FileManager.default.removeItem(atPath: file)
        Log.note("fishing", "path_cleared part=all")
    }
}
