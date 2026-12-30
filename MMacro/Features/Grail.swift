import Foundation

/// Auto Chalice: offer each biome's item once at the Grail; each new biome joins the boost (chalice.py).
enum Chalice {
    static let HOUR = 3600.0
    static let WARN = "Auto Chalice is unlikely to help most players. It lowers fish points a lot and is mostly "
        + "worth it only for the leaderboard.\n\nTurn it on anyway?"
    /// biome -> (item, luck %, roll speed %)
    static let BOOST: [String: (String, Double, Double)] = [
        "WINDY": ("Wind Essence", 2, 1), "SNOWY": ("Icicle", 2, 1), "RAINY": ("Rainy Bottle", 2, 1),
        "SAND STORM": ("Hour Glass", 3, 1.5), "HELL": ("Eternal Flame", 5, 2.5), "STARFALL": ("Piece of Star", 5, 2.5),
        "HEAVEN": ("Feather Vial", 5, 2.5), "CORRUPTION": ("Curruptaine", 10, 5), "NULL": ("NULL", 10, 5),
    ]
    static let ORDER = ["WINDY", "SNOWY", "RAINY", "SAND STORM", "HELL", "STARFALL", "HEAVEN", "CORRUPTION", "NULL"]

    /// "(Event) Sand Storm" / "sandstorm" -> "SAND STORM"; "" if not a boost biome.
    static func key(_ name: String?) -> String {
        let n = (name ?? "").uppercased().replacingOccurrences(of: "(EVENT)", with: "").filter { !$0.isWhitespace }
        return BOOST.keys.first { $0.replacingOccurrences(of: " ", with: "") == n } ?? ""
    }

    /// The biomes in the boost and when it runs out (wall clock, so a restart keeps it).
    final class Boost {
        private(set) var active: [String]
        private(set) var until: Double

        init(active: Any? = nil, until: Any? = nil) {
            self.active = ((active as? [Any]) ?? []).compactMap { $0 as? String }.filter { BOOST[$0] != nil }
            self.until = (until as? NSNumber)?.doubleValue ?? 0
        }

        @discardableResult
        func live(_ now: Double = wall()) -> [String] {
            if !active.isEmpty && now >= until { active = [] }
            return active
        }

        /// A picked boost biome that isn't in the boost yet.
        func due(_ biome: String, _ picked: Set<String>, _ now: Double = wall()) -> Bool {
            !biome.isEmpty && picked.contains(biome) && !live(now).contains(biome)
        }

        func offered(_ biome: String, _ now: Double = wall()) {
            if !live(now).contains(biome) { active.append(biome) }
            until = now + HOUR
        }

        func left(_ now: Double = wall()) -> Int { live(now).isEmpty ? 0 : max(0, Int(until - now)) }
        func luck(_ now: Double = wall()) -> Double { live(now).reduce(0) { $0 + (BOOST[$1]?.1 ?? 0) } }
        func speed(_ now: Double = wall()) -> Double { live(now).reduce(0) { $0 + (BOOST[$1]?.2 ?? 0) } }
        var saved: [String: Any] { ["chalice_active": active, "chalice_until": until] }
    }

    static func pct(_ n: Double) -> String { (n == n.rounded() ? String(Int(n)) : String(n)) + "%" }
}

/// Grail of Resonance: a timed walk from spawn (once the camera is lined up), look up, make the offer (grail.py).
enum Grail {
    // ends at the Grail's base (one hop up its step), so a short or long walk stops in the same spot;
    // walks into the step before the river, then hops, so a slow or fast walk can't jump early;
    // past the bridge: up the slope into the wall, then straight to the first ladder
    static let ROUTE = "h45 3.00 []; h0 2.65 []; s 0.05 []; h270 0.80 []; s 0.05 []; h90 0.60 []; s 0.05 []; h180 0.07 []; s 0.05 []; h0 6.95 [0.0]; s 0.05 []; h90 1.60 []; s 0.05 []; h0 1.40 []; h45 0.08 []; h0 2.60 []; h45 0.64 [0.0,0.1,0.2,0.3,0.4,0.5]; s 0.05 []; h0 2.25 [0.0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1.0,1.1,1.2,1.3,1.4,1.5,1.6,1.7,1.8,1.9,2.0,2.1]; s 0.05 []; h270 0.50 []; s 0.05 []; h0 1.65 [0.0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1.0,1.1,1.2,1.3,1.4,1.5]; s 0.15 []; h90 0.43 [0.0]; h45 2.00 []; h135 1.31 []; s 0.29 [0.16]; h270 0.25 []; h180 0.31 []; s 0.25 [0.19]; s 0.24 [0.0]; h135 0.20 []; s 0.40 []; s 0.24 [0.0]; h90 0.50 []; s 0.40 []; s 0.11 [0.03]; h180 0.47 []; s 0.61 []; h90 2.80 [0.0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1.0,1.1,1.2,1.3,1.4]; h0 0.35 []; s 0.30 []; h270 0.50 []; h0 0.30 []; s 0.18 [0.0]; h45 0.30 []; s 0.40 []; s 0.20 [0.0]; h45 0.29 []; s 0.41 []; s 0.13 [0.0]; h90 0.60 []; s 0.40 []; s 0.22 [0.0]; h90 0.16 []; h0 0.40 []; s 0.24 []; s 0.19 [0.0,0.08]; h45 0.45 []; s 0.40 []; s 0.18 [0.0]; h0 0.30 []; s 0.40 []; s 0.20 [0.0]; h45 0.25 []; s 0.40 []; h0 0.32 [0.0]; s 0.47 []; h0 0.79 [0.0]; s 0.30 []; h90 0.64 []; s 0.12 []; h270 0.35 []; h180 0.21 []; h180 0.19 []; s 0.60 []; s 0.22 [0.1]; h180 0.15 [0.07]; s 0.38 []; s 0.22 []; h45 0.54 [0.13,0.43,0.51,0.48]; h90 0.34 [0.14]; h90 0.27 []; s 0.02 []; h135 0.21 [0.16,0.19]; h45 0.54 [0.0,0.12]; s 0.92 []; h0 0.87 [0.0,0.1,0.2,0.3,0.4,0.5]; s 0.30 []; h270 1.03 [0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9]; h315 0.62 []; s 0.30 []; h180 0.14 []; h270 0.26 []; h0 0.20 []; s 0.15 []; h270 0.42 []; h0 0.89 []; h90 2.20 []; h0 0.14 []; h90 0.10 []; h90 0.60 [0.0]"

    static let KEYS: [Int: String] = [0: "s", 45: "sa", 90: "a", 135: "wa", 180: "w", 225: "wd", 270: "d", 315: "sd"]
    static let FLICK = 0.067             // in-between directions: both neighbouring key sets, half the time each
    static let TAP = 0.05

    typealias Leg = (heading: Double?, secs: Double, taps: [Double])

    /// k = time scale: 1.25 without VIP, which walks slower.
    static func legs(_ text: String, _ k: Double = 1.0) -> [Leg] {
        text.split(separator: ";").compactMap { raw in
            let leg = raw.trimmingCharacters(in: .whitespaces)
            guard let sp = leg.firstIndex(of: " ") else { return nil }
            let head = String(leg[..<sp]), rest = String(leg[leg.index(after: sp)...])
            let parts = rest.components(separatedBy: "[")
            guard parts.count == 2, let secs = Double(parts[0].trimmed) else { return nil }
            let taps = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " ]")).split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return (head == "s" ? nil : Double(head.dropFirst()), secs * k, taps.map { $0 * k })
        }
    }

    /// [(t, "down"|"up", key)] for the legs, and the total time. A key held across a joint isn't pressed again.
    static func events(_ legs: [Leg]) -> (Fishing.Route, Double) {
        var ev = [(Double, String, String)](), jumps = [[Double]](), t = 0.0
        for (h, secs, taps) in legs {
            var spans = [(Double, Double, String)]()
            if let h = h {
                let hi = Int(h)
                if hi % 45 == 0 {
                    spans = [(t, t + secs, KEYS[((hi % 360) + 360) % 360] ?? "")]
                } else {
                    let lo = Int(h / 45) * 45
                    var s = t
                    while s < t + secs - 1e-9 {
                        for k in [KEYS[lo % 360] ?? "", KEYS[(lo + 45) % 360] ?? ""] {
                            let e = min(s + FLICK / 2, t + secs)
                            if e > s { spans.append((s, e, k)) }
                            s = e
                        }
                    }
                }
            } else {
                spans = [(t, t + secs, "")]
            }
            for (s, _, k) in spans { ev.append((s, "set", k)) }
            jumps += taps.map { [t + $0, t + $0 + TAP] }
            t += secs
        }
        ev.append((t, "set", ""))
        // taps under 0.25 s apart are one hold: a held Space jumps again on each landing, a short tap can be missed
        var merged = [[Double]](), last = -1.0
        for j in jumps.sorted(by: { ($0[0], $0[1]) < ($1[0], $1[1]) }) {
            if !merged.isEmpty && j[0] - last < 0.25 {
                merged[merged.count - 1][1] = max(merged[merged.count - 1][1], j[1])
            } else {
                merged.append(j)
            }
            last = j[0]
        }
        ev += merged.map { ($0[0], "down", " ") } + merged.map { ($0[1], "up", " ") }
        var out = [(Double, String, String)](), held = Set<Character>()
        for (tm, how, k) in ev.enumerated().sorted(by: { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }).map({ $0.element }) {
            if how != "set" {
                out.append((tm, how, k))
                continue
            }
            let want = Set(k)
            out += held.subtracting(want).sorted().map { (tm, "up", String($0)) }
            out += want.subtracting(held).sorted().map { (tm, "down", String($0)) }
            held = want
        }
        let sorted = out.enumerated().sorted {
            ($0.element.0, $0.element.1 == "down" ? 1 : 0, $0.offset) < ($1.element.0, $1.element.1 == "down" ? 1 : 0, $1.offset)
        }.map { $0.element }
        return (sorted, t)
    }

    /// What each Resonance asks for, as the screen read squashes it ("a" reads as "o") -> its biome.
    static let BIOME_OF = ["windessence": "windy", "icicle": "snowy", "roinybottle": "rainy", "hourgloss": "sandstorm",
                           "eternolflome": "hell", "pieceofstor": "starfall", "curruptoine": "corruption",
                           "feotherviol": "heaven", "null": "null"]
    /// "Resonance of <word>" -> the biome; the title alone says it, no task line needed.
    static let TITLE_BIOME: [(String, String)] = [("wind", "windy"), ("frost", "snowy"), ("sea", "rainy"),
                                                  ("sand", "sandstorm"), ("flame", "hell"), ("star", "starfall"),
                                                  ("corruption", "corruption"), ("darkness", "null")]

    static func squash(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "a", with: "o")
    }

    /// The (squashed) item a Resonance task line asks for, or nil.
    static func itemFor(_ task: String) -> String? { BIOME_OF.keys.sorted().first { Fuzzy.has(task, $0) } }

    /// The biome for a Resonance quest, from its title or else its task line. nil if unread.
    static func biomeFor(_ title: String, _ task: String = "") -> String? {
        let word = Fuzzy.fold(title).components(separatedBy: "of").last ?? ""
        if let hit = TITLE_BIOME.first(where: { word.hasPrefix(Fuzzy.fold($0.0)) }) { return hit.1 }
        return itemFor(task).flatMap { BIOME_OF[$0] }
    }

    /// Is this biome the one wanted? Spacing and case are ignored ("SAND STORM").
    static func biomeIs(_ now: String?, _ biome: String?) -> Bool {
        guard let b = biome, !b.isEmpty else { return false }
        return squash(now ?? "") == squash(b)
    }

    /// The last biome announced in game ("" if none). Only the log's last MB is read.
    static func currentBiome() -> String {
        guard let path = RobloxLog.newest(), let h = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? h.close() }
        let size = RobloxLog.stat(path).size
        try? h.seek(toOffset: size > 1 << 20 ? size - (1 << 20) : 0)
        let data = (try? h.readToEnd()) ?? Data()
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").suffix(4000)
        return lines.reversed().lazy.compactMap { RobloxLog.biome(String($0)) }.first ?? ""
    }

    /// Every key timed from one start so nothing drifts: sleeps to 2 ms before each, then waits it out.
    static func play(_ ev: Fishing.Route, _ halt: () -> Bool) -> Bool {
        let start = mono()
        defer { Input.releaseAll(focus: false) }
        for (t, how, k) in ev {
            let end = start + t
            while true {
                let left = end - mono()
                if left <= 0 { break }
                if halt() { return false }
                if left > 0.003 { Thread.sleep(forTimeInterval: min(left - 0.002, 0.05)) }
            }
            if how == "down" { _ = Input.keyDown(k) } else { Input.keyUp(k) }
        }
        return true
    }

    static func drag(_ dy: Int, _ n: Int) {
        let c = Game.clientBox(0, 0, 1, 1)
        Input.glide(c.cx, c.cy)
        Input.button("right", true)
        defer { Input.button("right", false) }
        for _ in 0..<n {
            Input.relative(dx: 0, dy: dy)
            rest(0.02)
        }
        Game.paced(0.6)
    }

    /// The Offer prompt's text ("x1 Hour Glass required Offer"), "" if not in sight.
    static func prompt() -> String {
        let b = Game.clientBox(0.15, 0.15, 0.85, 0.85)
        let text = Crafter.read((Double(b.l), Double(b.t), Double(b.r), Double(b.b))).map { $0.text }.joined(separator: " ")
        return Fuzzy.has(text, "required") ? text : ""
    }

    /// Camera up as soon as the walk ends (the mouse only moves down), so a small miss still shows the prompt.
    static func lookUp() -> String {
        drag(50, 30)
        for _ in 0..<4 {
            let seen = prompt()
            if !seen.isEmpty { return seen }
            Game.paced(0.5)
        }
        return ""
    }

    /// The prompt names `item`, or another item of the same biome (screen reads mangle names).
    static func sameBiome(_ seen: String, _ item: String) -> Bool {
        if Fuzzy.has(seen, item) || Fuzzy.has(squash(seen), item) { return true }
        guard let asked = BIOME_OF.keys.sorted().first(where: { Fuzzy.has(squash(seen), $0) }) else { return false }
        return BIOME_OF[asked] == BIOME_OF[item]
    }

    /// Walk to the Grail and offer. True once the prompt (naming `item`, if given) was seen and E pressed.
    static func offer(_ halt: () -> Bool, _ say: (String) -> Void, item: String = "", tries: Int = 2, vip: Bool = true) -> Bool {
        let (ev, _) = events(legs(ROUTE, vip ? 1.0 : 1.25))
        for go in 1...tries {
            if halt() || !(Fishing.respawn(halt) && Game.alignCamera(halt)) { return false }
            Game.paced(0.5)
            if !play(ev, halt) { return false }
            Game.paced(0.8)
            let seen = lookUp()
            if halt() { return false }                     // the biome may have ended while looking
            if !seen.isEmpty && (item.isEmpty || sameBiome(seen, item)) {
                Input.tap("e")
                Game.paced(2.0)
                say("grail_offered prompt=\"\(seen)\"")
                return true
            }
            say("WARN grail_no_prompt seen=\"\(seen)\" want=\"\(item)\" attempt=\(go)/\(tries)")
        }
        return false
    }
}
