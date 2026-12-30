import Foundation

/// Quest Board: claim finished papers, accept the picked kinds, dismiss the rest (questboard.py).
enum QuestBoard {
    typealias Row = Selector.Line
    typealias MenuRow = (text: String, x: Int, y: Int, ticked: Bool)
    typealias Step = (keys: String, secs: Double, jump: Bool)

    /// Key events for a walk from the squared camera (S east, W west, A south, D north); k scales the time.
    static func legs(_ k: Double, _ steps: [Step]) -> Fishing.Route {
        var ev = [(Double, String, String)](), t = 0.0
        for st in steps {
            ev += st.keys.map { (t, "down", String($0)) }
            if st.jump { ev += [(t, "down", " "), (t + 0.15, "up", " ")] }
            t += st.secs * k
            ev += st.keys.map { (t, "up", String($0)) }
            t += 0.1
        }
        return ev.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map { $0.element }
    }

    // Each walk leans into a wall to find its spot, backs off, then jumps the step.
    // Board: line up north, over the step, on until the board stops you.
    static let BOARD: [Step] = [("d", 1.1, false), ("s", 4.4, false), ("w", 0.15, false), ("s", 2.4, true)]
    // Lime: west into the beach fence, step off it, south down the beach, west to his bench.
    static let LIME: [Step] = [("w", 5.5, false), ("s", 0.1, false), ("d", 3.55, false), ("w", 1.7, false)]
    static let TO_BOARD = legs(1.0, BOARD), TO_BOARD_FREE = legs(1.25, BOARD)

    static let KINDS: [(String, String)] = [("aura", "Aura Hunt"), ("biome", "Biome Breakthrough"), ("meditation", "Meditation"),
                                            ("fishing", "Fishing"), ("delivery", "Delivery (Lime, Stella, Jake)"),
                                            ("resonance", "Resonance (Grail)"), ("player", "Player Hunt")]
    static let OPEN_S = 4.0
    static let MAX_ACTIVE = 3            // most quests the board holds at once
    static var lastDone: [String: [String]] = ["claim": [], "accept": [], "dismiss": []]     // titles, last visit
    static var CLAIM_SHOT: String { Paths.inApp("claim_missed.png") }
    static var lastShot: Data?           // the board after a claim, or the end of a Player Hunt
    static var lastHunt: (servers: Int, progress: (Int, Int)?, back: Bool) = (0, nil, true)   // back = in our server again
    /// Board quest names, for the "Quests to skip" picker.
    static let QUESTS = [
        "Player Hunt", "Basic Hunt", "Epic Hunt", "Unique Hunt", "Legendary Hunt", "Mythic Hunt",
        "Windy Breakthrough", "Snowy Breakthrough", "Rainy Breakthrough", "Sandstorm Breakthrough",
        "Hell Breakthrough", "Starfall Breakthrough", "Corruption Breakthrough", "Null Breakthrough",
        "Heaven Breakthrough", "Finding a person", "A symbol of luck", "Resonance of Wind", "Resonance of Frost",
        "Resonance of Sea", "Resonance of Sand", "Resonance of Flame", "Resonance of Star", "Resonance of Darkness",
        "Resonance of Corruption", "Meditation I", "Meditation II", "Delivery I", "Delivery II", "Delivery III",
        "Delivery IV", "Delivery V", "River Angler", "Minnow Rookie", "Deep-Sea Hunter", "Legendary Fisher",
        "Kill Players", "Find and talk to Jester", "Collect clovers", "Give Lucky Potions and Speed Potions to Lime",
        "Give Eternal Flame to Stella", "Give Strange Potion I to Mari", "Give Potion of Bound to Lime",
        "Give Warp Potion to Jake", "Catch common fish", "Fish up pieces of trash", "Catch uncommon fish",
        "Catch rare fish"
    ]
    static let BREAK_BIOMES = ["WINDY", "RAINY", "SNOWY", "SAND STORM", "HELL", "STARFALL", "CORRUPTION", "NULL",
                               "HEAVEN"]
    static let RES_BIOMES = BREAK_BIOMES
    static let TITLE: (Double, Double, Double, Double) = (0.02, 0.04, 0.98, 0.15)
    static let ROMAN: Set<String> = ["I", "II", "III", "IV", "V"]

    static func skipList(_ text: String) -> [String] {
        text.components(separatedBy: ",").map { $0.trimmed }.filter { !$0.isEmpty }
    }

    private static let TOKEN = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "|!"))     // | or ! is a read I

    /// Does this paper match a "skip" line? Lines with a tier (II, III) need those words in a row; others need every
    /// word of 3+ letters somewhere in its title or task (long words may be a little off).
    static func listed(_ title: String, _ objects: String, _ skip: [String]) -> Bool {
        let toks = { (text: String) in text.components(separatedBy: TOKEN.inverted).filter { !$0.isEmpty }.map { Fuzzy.fold($0) } }
        let seen = toks(title + " " + objects), lines = [toks(title), toks(objects)]
        func run(_ ws: [String]) -> Bool {              // a phrase with a numeral: word for word in the title or the task
            if lines.contains(where: { line in line.indices.contains { i in i + ws.count <= line.count && Array(line[i..<(i + ws.count)]) == ws } }) {
                return true
            }
            if ws.count < 2 { return false }
            // words read run together: the numeral must not go on (I is not II or IV)
            let p = NSRegularExpression.escapedPattern(for: ws.joined()) + "(?![iv])"
            return Re.search(p, Fuzzy.fold(title)) != nil || Re.search(p, Fuzzy.fold(objects)) != nil
        }
        func on(_ w0: String) -> Bool {
            let w = Fuzzy.fold(w0)
            return seen.contains(w) || (w.count >= 5 && seen.contains { Fuzzy.same(w, $0, cutoff: 0.85) })
        }
        for p in skip {
            if p.split(separator: " ").contains(where: { ROMAN.contains($0.uppercased()) }) {
                if run(toks(p)) { return true }
                continue
            }
            let words = p.split(separator: " ").map(String.init).filter { Fuzzy.fold($0).count >= 3 }
            if !words.isEmpty && words.allSatisfy(on) { return true }
            let all = Fuzzy.fold(title + " " + objects)
            if words.count > 1 && words.allSatisfy({ all.contains(Fuzzy.fold($0)) }) { return true }     // the phrase read run together
        }
        return false
    }

    private static func key(_ biome: String) -> String { Grail.squash(biome.uppercased().replacingOccurrences(of: "(EVENT)", with: "")) }

    /// A Breakthrough is for one of the picked biomes (none picked: any).
    static func breaksIn(_ title: String, _ biomes: [String]) -> Bool {
        let t = Grail.squash(clean(title))
        return biomes.isEmpty || biomes.contains { !key($0).isEmpty && t.contains(key($0)) }
    }

    /// A Resonance is for one of the picked biomes (none picked: any).
    static func resWanted(_ title: String, _ task: String = "") -> Bool {
        let picks = Settings.load().strings("quest_res_biomes") ?? []
        let b = Grail.biomeFor(title, task)
        return picks.isEmpty || picks.contains { Grail.biomeIs($0, b) }
    }
    static let TASK_WORDS = ["give", "roll", "catch", "kill", "offer", "collect", "play the game", "find and", "fish", "talk",
                             "discover"]
    static let OTHER = ["symbol", "clover"]
    static let NPCS: [(String, String)] = [("lime", "Lime"), ("stella", "Stella"), ("jake", "Jake"), ("mari", "Mari")]

    static func has(_ text: String, _ words: String...) -> Bool { words.contains { Fuzzy.has(text, $0) } }
    static func has(_ text: String, _ words: [String]) -> Bool { words.contains { Fuzzy.has(text, $0) } }

    /// A quest's task line (it starts with a doing word), not its title.
    static func taskLine(_ s: String) -> Bool {
        let f = Fuzzy.fold(s)
        return s.drop(while: { $0 == " " }).hasPrefix("-")
            || TASK_WORDS.contains { Fuzzy.has(String(f.prefix(Fuzzy.fold($0).count + 1)), $0) }
    }

    /// Who a delivery goes to, from its task line.
    static func npc(_ objects: String) -> String? { NPCS.first { has(objects, $0.0) }?.1 }

    /// Which kind a paper is. "other" = one MMacro can't do; nil = unread (left alone).
    /// "mari" and "jester" need a merchant visit; "player" and "resonance" have their own runs.
    static func kind(_ t: String, _ o: String = "") -> String? {
        if has(t, "breakthrough") { return "biome" }          // a Breakthrough's task can name another kind
        if has(t, "player") || has(o, "kill") { return "player" }
        if has(t, "delivery") { return npc(o) == "Mari" ? "mari" : "delivery" }
        if has(t, "finding") || has(o, "jester") { return "jester" }
        if has(t, "resonance") || has(o, "offer") { return "resonance" }
        if has(t + " " + o, OTHER) { return "other" }
        if has(t, "angler", "rookie", "hunter", "fisher") || has(o, "fish", "trash") { return "fishing" }
        if has(t, "meditation") || has(o, "play the game") { return "meditation" }
        if has(t, "breakthrough") || has(o, "biome") { return "biome" }
        if has(t, "hunt") { return "aura" }
        return nil
    }

    /// Screen box inside the board's right-hand panel, in panel fractions (it keeps a 0.623 shape).
    static func panel(_ fx0: Double, _ fy0: Double, _ fx1: Double, _ fy1: Double) -> Crafter.Box {
        let c = Game.clientBox(0, 0, 1, 1)
        let cw = Double(c.w), ch = Double(c.h)
        let w = min(0.2 * cw, 0.623 * 0.6 * ch), h = w / 0.623
        let left = Double(c.l) + 0.98 * cw - w, top = Double(c.t) + 0.5 * ch - h / 2
        return (Double(Int(left + fx0 * w)), Double(Int(top + fy0 * h)), Double(Int(left + fx1 * w)), Double(Int(top + fy1 * h)))
    }

    static func mid(_ b: Crafter.Box) -> (Int, Int) { (Int((b.0 + b.2) / 2), Int((b.1 + b.3) / 2)) }
    static func box(_ b: IBox) -> Crafter.Box { (Double(b.l), Double(b.t), Double(b.r), Double(b.b)) }

    static let ACCEPT = (0.06, 0.915, 0.47, 0.975)      // Claim Rewards sits here too once accepted
    static let DISMISS = (0.53, 0.915, 0.94, 0.975)

    static func text(_ b: Crafter.Box) -> String { Crafter.read(b).map { $0.text }.joined(separator: " ") }

    /// The paper's title, from the left edge. On small windows player list rows reach into its right side.
    static func titleText(_ b: Crafter.Box) -> String {
        let rows = Crafter.read(b)
        let midX = b.0 + 0.56 * (b.2 - b.0)
        let left = rows.filter { Double($0.x) < midX }.map { $0.text }.joined(separator: " ")
        return left.isEmpty ? rows.map { $0.text }.joined(separator: " ") : left
    }

    /// (title, objects, buttons) of the shown paper; tries again while it's still sliding in.
    static func paper() -> (String, String, String) {
        var got = ("", "", "")
        for _ in 0..<3 {
            got = (titleText(panel(TITLE.0, TITLE.1, TITLE.2, TITLE.3)), text(panel(0.05, 0.31, 0.95, 0.6)), text(panel(0.04, 0.9, 0.96, 0.99)))
            if !got.0.isEmpty && has(got.2, "dismiss") { return got }      // Dismiss is always there
            Game.paced(0.5)
        }
        return got
    }

    static func same(_ a: String, _ b: String) -> Bool { Fuzzy.same(a, b) }

    static let NAME_WORDS = ["Player", "Hunt", "Hunter", "Legendary", "Fisher", "Deep-Sea", "River", "Angler", "Rookie", "Unique",
                             "Resonance", "of", "Flame", "Wind", "Frost", "Sea", "Sand", "Star", "Darkness", "Corruption",
                             "Breakthrough", "Meditation", "Delivery", "Finding", "a", "person", "symbol", "luck", "I", "II", "III",
                             "Hell", "Starfall", "Windy", "Snowy", "Rainy", "Sandstorm", "Null", "Basic", "Epic", "Mythic", "Minnow"]
    static let KNOWN: [String: String] = {
        var out = [String: String]()
        for w in NAME_WORDS { out[Fuzzy.fold(w)] = w }
        return out
    }()

    /// One read word put right: a known word's look-alike, or two run together ("RoinyBreokthrough").
    static func word(_ w: String) -> String {
        if w.contains(where: { $0.isNumber }) { return w }
        let f = Fuzzy.fold(w)
        if let k = KNOWN[f] { return k }
        let chars = Array(f)
        if chars.count >= 4 {
            for i in 2..<(chars.count - 1) {
                let a = String(chars[..<i]), b = String(chars[i...])
                if let ka = KNOWN[a], let kb = KNOWN[b], ka.count > 1, kb.count > 1 { return ka + " " + kb }
            }
        }
        return w
    }

    /// Fix misread words in a title ("Ployer Hunt #1" -> "Player Hunt #1"); others are left as read.
    static func clean(_ title: String) -> String {
        title.split(separator: " ").map { raw -> String in
            let w = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: ".,!?:;\""))
            let fixed = word(w)
            return fixed.isEmpty ? String(raw) : fixed
        }.joined(separator: " ")
    }

    static func isOpen() -> Bool { has(Crafter.text(panel(0.05, 0.2, 0.95, 0.33), fast: true), "bject") }      // polled

    /// A side button `steps` below Inventory: 1 = Quests, 2 = Daily Quests.
    static func questsBox(_ steps: Int = 1) -> IBox? {
        guard let c = Points.box("mainInterfaceCollection"), let i = Points.box("mainInterfaceInventory") else { return nil }
        let d = (i.t - c.t) * steps
        return IBox(i.l, i.t + d, i.r, i.b + d)
    }

    /// Is the red count dot on that side button? (on Quests: a quest finished, or one was just accepted)
    static func badge(_ steps: Int = 1) -> Bool {
        guard let b = questsBox(steps) else { return false }
        let s = b.w
        let img = Screen.grab(IBox(b.r - s * 3 / 10, b.t - s / 8, b.r + s / 8, b.t + s * 3 / 10))
        var n = 0
        for i in 0..<img.count {
            let r = Int(img.px[i * 3]), g = Int(img.px[i * 3 + 1]), bl = Int(img.px[i * 3 + 2])
            if r > 200 && g < 140 && bl < 150 && r - g > 90 { n += 1 }
        }
        return n >= max(6, s * s / 600)
    }

    /// Is the tick box at the right end of a Quests menu row (screen y) ticked? An empty one is just its frame.
    static func ticked(_ y: Int) -> Bool {
        let c = Game.clientBox(0, 0, 1, 1)
        let cx = Double(c.l) + 0.7355 * Double(c.w), r = 0.006 * Double(c.w)
        let img = Screen.grab(IBox(Int(cx - r), Int(Double(y) - r), Int(cx + r), Int(Double(y) + r)))
        if img.isEmpty { return false }
        var n = 0
        for i in 0..<img.count where min(img.px[i * 3], img.px[i * 3 + 1], img.px[i * 3 + 2]) > 200 { n += 1 }
        return Double(n) / Double(img.count) > 0.08
    }

    /// The Quests menu's right-hand rows, top to bottom (opening it clears the dot too). nil if it never read.
    static func menuRows(_ halt: () -> Bool) -> [MenuRow]? {
        guard let b = questsBox(), !halt() else { return nil }
        let c = Game.clientBox(0, 0, 1, 1)
        let look = { () -> [Row] in
            Crafter.read(box(Game.clientBox(0.25, 0.25, 0.75, 0.75)))
                .filter { Double($0.x) > Double(c.l) + 0.42 * Double(c.w) }.sorted { $0.y < $1.y }
        }
        let up = { (rows: [Row]) in rows.contains { has($0.text, "quest") } }
        var rows = [Row]()
        for _ in 0..<2 {                                 // a click lost to lag: the menu isn't up, click once more
            Input.click(b.cx, b.cy, park: false)
            Game.paced(1.5)
            rows = look()
            if up(rows) || halt() { break }
        }
        var shown = up(rows)
        var all = [MenuRow](), seenRows = Set<String>()
        let marked = { (view: [Row]) -> [MenuRow] in view.map { ($0.text, $0.x, $0.y, ticked($0.y)) } }     // read while it's open
        if shown {                                       // board quests sit under the story ones: read the list from the top down
            wheel(-12)
            var view = look()
            all = marked(view)
            var down = 0                                 // how far the list has moved up so far
            for _ in 0..<8 {
                if halt() { break }
                wheel(2)
                view = look()
                let was = down
                (all, down) = joined(all, marked(view.filter { !header($0.text) }), was)
                if down - was < 5 { break }              // the end of the list
            }
            seenRows = Set(view.map { $0.text })
        }
        // still open = its own rows still read (the board shows 'quest' too); else a second click reopens it
        let still = { (now: [Row]) in now.filter { seenRows.contains($0.text) }.count >= max(1, seenRows.count / 2) }
        for _ in 0..<2 {                                 // shut it, and make sure it is (a late open shows here too)
            if !shown || halt() { break }
            Input.click(b.cx, b.cy, park: false)
            Game.paced(0.8)
            shown = still(look())
        }
        return up(rows) ? all : nil
    }

    static let LIST_AT = (0.58, 0.55)    // middle of the Quests menu's list

    /// Scroll the Quests menu's list; down for a positive count.
    static func wheel(_ notches: Int) {
        let c = Game.clientBox(0, 0, 1, 1)
        let x = Int(Double(c.l) + LIST_AT.0 * Double(c.w)), y = Int(Double(c.t) + LIST_AT.1 * Double(c.h))
        Input.glide(x, y)                                // Roblox scrolls only what it has seen the mouse over
        Input.moveTo(x + 3, y + 3)
        for _ in 0..<abs(notches) {
            Input.scroll(notches > 0 ? 1 : -1)
            Game.paced(0.05)
        }
        Game.paced(0.6)
    }

    static func header(_ t: String) -> Bool { Fuzzy.same(t, "Quests") }

    /// `rows` with a read taken after scrolling down joined on, y kept as if the list were one long page. `was`: how
    /// far it had moved before. Each read's half-cut line at the edge is garbage, so they join in the middle of what
    /// both show. Returns (rows, how far it has moved now).
    static func joined(_ rows: [MenuRow], _ more: [MenuRow], _ was: Int) -> ([MenuRow], Int) {
        let old = rows.filter { !header($0.text) }
        guard let last = old.last, let top = more.first else { return (rows, was) }
        var gaps = [Int]()
        for a in old where fraction(a.text) == nil {
            for b in more where Fuzzy.same(a.text, b.text, cutoff: 0.9) && a.y - b.y > was - 5 { gaps.append(a.y - b.y) }
        }
        let moved = { (down: Int) -> [MenuRow] in more.map { ($0.text, $0.x, $0.y + down, $0.ticked) } }
        if gaps.isEmpty {                                // nothing in common: all of it is new
            let down = last.y - top.y + 10
            return (rows + moved(down), down)
        }
        var down = gaps[0], votes = 0
        for g in gaps {
            let n = gaps.filter { abs(g - $0) < 5 }.count
            if n > votes { (down, votes) = (g, n) }
        }
        let cut = Double(top.y + down + last.y) / 2
        return (rows.filter { Double($0.y) < cut } + moved(down).filter { Double($0.y) >= cut }, down)
    }

    /// (have, goal) from a progress read like "2 / 5", "0-/-5", "O / 5" or "3 I 5", else nil.
    static func fraction(_ text: String) -> (Int, Int)? {
        let t = Re.sub("(?<![A-Za-z])[oOQD](?![A-Za-z])", "0", text)        // a lone 0 reads as a letter
        guard let m = Re.search("(\\d+)\\D{0,3}[/|\\\\]\\D{0,3}(\\d+)", t) ?? Re.search("(\\d+) [lIi1] (\\d+)", t),
              let a = Int(m[1] ?? ""), let b = Int(m[2] ?? ""), a <= b else { return nil }
        return (a, b)
    }

    /// The menu split into quests, top to bottom: [(title row, the rows under it)].
    static func quests(_ rows: [MenuRow]) -> [(MenuRow, [MenuRow])] {
        var out = [(MenuRow, [MenuRow])](), inTask = false
        for r in rows {
            if fraction(r.text) != nil {
                inTask = false
            } else if taskLine(r.text) {
                inTask = true
            } else if !inTask || (kind(r.text) != nil && kind(r.text) != "other" && !Fuzzy.fold(r.text).hasSuffix("resononce")),
                      !(out.last.map { $0.1.isEmpty && kind($0.0.text) != nil } ?? false) {
                inTask = false                           // a known name ends the task above, even if its count misread
                out.append((r, []))
                continue
            }
            if !out.isEmpty { out[out.count - 1].1.append(r) }
        }
        return out
    }

    static func under(_ rows: [MenuRow], _ top: MenuRow) -> [MenuRow] {
        quests(rows).first { $0.0.y == top.y && $0.0.text == top.text }?.1 ?? []
    }

    /// Every progress bar under the title reads full ("5 / 5").
    static func full(_ rows: [MenuRow], _ top: MenuRow) -> Bool {
        let got = under(rows, top).compactMap { fraction($0.text) }
        return !got.isEmpty && got.allSatisfy { $0.0 >= $0.1 }
    }

    /// (taken, finished titles, open [(title, task line)]) for board quests, off the Quests menu. nil if unread.
    static func menu(_ halt: () -> Bool) -> (Int, [String], [(String, String)])? {
        guard let rows = menuRows(halt) else { return nil }
        lastRows = rows.map { $0.text }
        var names = Set<String>()                        // read twice while scrolling (I and II are two quests)
        let titles = quests(rows).map { $0.0 }.filter { kind($0.text) != nil && names.insert(Fuzzy.fold(clean($0.text))).inserted }
        let done = titles.filter { $0.ticked || full(rows, $0) }.map { $0.text }
        let open = titles.filter { !done.contains($0.text) }.map { t in
            (t.text, under(rows, t).first { taskLine($0.text) }?.text ?? "")
        }
        return (titles.count, done, open)
    }

    /// Player Hunt's (kills, goal) off the Quests menu. Its tick counts as all kills done. nil if unread.
    static func huntProgress(_ halt: () -> Bool) -> (Int, Int)? {
        let rows = menuRows(halt) ?? []
        guard let top = quests(rows).map({ $0.0 }).first(where: { kind($0.text) == "player" }) else { return nil }
        let f = under(rows, top).lazy.compactMap { fraction($0.text) }.first
        if top.ticked { return f.map { ($0.1, $0.1) } ?? (0, 0) }
        return f
    }

    static func doneBy(_ p: (Int, Int)?) -> Bool { p.map { $0.0 >= $0.1 } ?? false }

    static func nextPaper() {
        let c = Game.clientBox(0, 0, 1, 1)
        Input.click(Int(Double(c.l) + 0.709 * Double(c.w)), c.cy, park: false)     // >
        Game.paced(1.0)
    }

    /// Is the Claim button lit? A greyed one (quest not done) has dim text.
    static func claimLit() -> Bool {
        let img = Screen.grab(Crafter.ibox(panel(ACCEPT.0, ACCEPT.1, ACCEPT.2, ACCEPT.3)))
        if img.isEmpty { return false }
        var n = 0
        for i in 0..<img.count {
            let hi = max(img.px[i * 3], img.px[i * 3 + 1], img.px[i * 3 + 2]), lo = min(img.px[i * 3], img.px[i * 3 + 1], img.px[i * 3 + 2])
            if hi > 200 && Int(hi) - Int(lo) > 100 { n += 1 }
        }
        return Double(n) / Double(img.count) > 0.02
    }

    /// Click Accept/Claim or Dismiss; true once it took (an accepted paper shows Claim; others leave).
    static func press(_ b: (Double, Double, Double, Double), _ title: String, _ say: (String) -> Void, _ what: String) -> Bool {
        let (x, y) = mid(panel(b.0, b.1, b.2, b.3))
        Input.click(x, y, park: false)
        Game.paced(2.0)                                  // its notice covers the buttons for a moment
        let (t, _, buttons) = paper()
        let ok = what == "accept" ? same(t, title) && has(buttons, "claim") : !t.isEmpty && !same(t, title)
        say(ok ? "quest_\(what) title=\"\(title)\"" : "WARN quest_\(what)_no_change title=\"\(title)\"")
        if !ok && what == "claim" && !FileManager.default.fileExists(atPath: CLAIM_SHOT), let png = Game.shotPNG() {
            FileManager.default.createFile(atPath: CLAIM_SHOT, contents: png)     // first miss only, to check against
        }
        return ok
    }

    /// Work the open board: claim `finished`, dismiss taken `drop` ones, then while a slot is free take picked
    /// papers and dismiss (or page past) the rest. Returns (claimed, accepted, dismissed, active).
    static func board(_ halt: () -> Bool, _ picked: Set<String>, _ say: (String) -> Void, _ taken: Int, _ finishedIn: [String],
                      _ dropIn: [String] = [], look: Bool = false, dismiss: Bool = false, skip: [String] = [],
                      biomes: [String] = []) -> (Int, Int, Int, Int) {
        var claimed = 0, accepted = 0, dismissed = 0
        var active = taken, finished = finishedIn, drop = dropIn, missed = Set<String>()
        var first: String?                               // first paper since the last change: back to it = done
        for _ in 0..<12 {
            if halt() || (finished.isEmpty && drop.isEmpty && !look && active >= MAX_ACTIVE) { break }
            let (title, objects, buttons) = paper()
            if title.isEmpty { break }
            let mine = finished.firstIndex { same($0, title) }
            let gone = drop.firstIndex { same($0, title) }
            let k = kind(title, objects)
            let lit = has(buttons, "claim") && !missed.contains(title) && claimLit()   // a greyed Claim reads too
            if !skip.isEmpty && !lit && mine == nil && listed(title, objects, skip) {      // on the skip list: away with it
                if press(DISMISS, title, say, "dismiss_listed") {
                    dismissed += 1
                    if !has(buttons, "accept") { active -= 1 }
                    if let g = gone { drop.remove(at: g) }
                    lastDone["dismiss", default: []].append(clean(title))
                    first = nil
                    continue
                }
            } else if let g = gone, !has(buttons, "accept"), !lit {                      // a lit Claim: it went through
                drop.remove(at: g)
                if press(DISMISS, title, say, "dismiss_failed_delivery") {
                    dismissed += 1
                    active -= 1
                    lastDone["dismiss", default: []].append(clean(title))
                    first = nil
                    continue
                }
            } else if mine != nil || lit {
                if let m = mine { finished.remove(at: m) }   // Claim didn't take: don't loop on it
                if let g = drop.firstIndex(where: { same($0, title) }) { drop.remove(at: g) }
                if !press(ACCEPT, title, say, "claim") {
                    missed.insert(title)                      // not again this visit
                } else {
                    claimed += 1
                    lastDone["claim", default: []].append(clean(title))
                    active -= 1
                    first = nil
                    continue
                }
            } else if has(buttons, "accept") && active < MAX_ACTIVE && !missed.contains(title) {
                if let k = k, picked.contains(k), k != "biome" || breaksIn(title, biomes), k != "resonance" || resWanted(title, objects) {
                    // only if the read paper is still on show: a late slide-in would take the Accept meant for the last
                    let now = paper()
                    if !same(now.0, title) {
                    } else if !skip.isEmpty && listed(now.0, now.1, skip) {      // its task line read in full this time
                        if press(DISMISS, title, say, "dismiss_listed") {
                            dismissed += 1
                            lastDone["dismiss", default: []].append(clean(title))
                            first = nil
                            continue
                        }
                    } else if press(ACCEPT, title, say, "accept") {
                        accepted += 1
                        lastDone["accept", default: []].append(clean(title))
                        active += 1
                    } else {
                        missed.insert(title)                 // the board refused it: not again this visit
                    }
                } else if k != nil && dismiss {
                    if press(DISMISS, title, say, "dismiss") {
                        dismissed += 1
                        lastDone["dismiss", default: []].append(clean(title))
                        first = nil
                        continue
                    }
                }
            }
            if first == nil {
                first = title
            } else if same(first!, title) {
                break                                        // been all the way round
            }
            nextPaper()
        }
        return (claimed, accepted, dismissed, active)
    }

    static let TURN_S = 1.5              // Left arrow held this long ~ half a turn

    /// Turn the camera left by holding the Left arrow: 1.5 s is about 180 degrees.
    static func turnRound(_ secs: Double = TURN_S) {
        _ = Input.keyDown("left")
        rest(secs)
        Input.keyUp("left")
    }

    /// The screen, small and grey, to tell whether the camera moved.
    static func view() -> [Double] {
        let img = Screen.grab(Game.clientBox(0.1, 0.15, 0.9, 0.85))
        var out = [Double]()
        for y in stride(from: 0, to: img.height, by: 16) {
            for x in stride(from: 0, to: img.width, by: 16) {
                let p = img.rgb(x, y)
                out.append(Double(p.0 + p.1 + p.2) / 3)
            }
        }
        return out
    }

    /// One camera turn that really happens: a lost key press shows as a view that barely changed.
    @discardableResult
    static func turnOnce(_ secs: Double, _ say: (String) -> Void) -> Bool {
        let before = view()
        for go in 0..<3 {
            turnRound(secs)
            Game.paced(0.5)
            let now = view()
            let n = min(now.count, before.count)
            let moved = n == 0 ? 0 : zip(now.prefix(n), before.prefix(n)).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(n)
            say(String(format: "turn_view_change=%.1f attempt=%d", moved, go + 1))
            if moved > 5 { return true }                 // no turn gives about 2, a half turn about 7.6
            say("WARN turn_dropped attempt=\(go + 1)/3")
        }
        return false
    }

    /// Reset, then square the camera, without the daily-rewards check (it held the walk up); that waits.
    static func squared(_ halt: () -> Bool, fresh: Bool = false) -> Bool {
        let later = Game.afterAlign
        Game.afterAlign = nil
        defer { if Game.afterAlign == nil { Game.afterAlign = later } }
        return (fresh || Fishing.respawn(halt)) && Game.alignCamera(halt)      // just joined: already at spawn
    }

    static let TALK_MAX_S = 20.0         // the whole talk, choices included
    static let GIVE_WORDS = ["give", "deliver", "brought", "hand"]
    static let BYE_WORDS = ["bye", "leave", "nevermind", "later"]

    /// who -> (steps, or nil for the cauldron walk; camera turn after)
    static let TO_NPC: [String: ([Step]?, Double)] = [
        "Jake": (BOARD + [("a", 1.45, false), ("s", 0.45, false), ("d", 0.7, false), ("a", 1.45, false), ("s", 0.7, false)], 1.5),
        "Lime": (LIME, 0.0),
        "Stella": (nil, 0.0),
    ]

    /// (what the open talk box says, its choice rows); ("", []) with none open.
    static func dialogue() -> (String, [Row]) {
        guard let cb = Points.box("dialogueChoicesFrame") else { return ("", []) }
        let h = Double(cb.w) / 3.031                     // choices are the box's bottom strip
        let said = Crafter.read((Double(cb.l), Double(cb.t) - 0.83 * h, Double(cb.r), Double(cb.t) - 0.08 * h), fast: true)
            .map { $0.text }.joined(separator: " ")     // polled through the talk: the quick reader
        // a "Player will automatically rejoin." line can lie over the choices
        return (said, said.isEmpty ? [] : Crafter.read(box(cb)).filter { !Fuzzy.has($0.text, "automatically rejoin") })
    }

    /// The choice that hands the item over: one that says so, else a lone choice that isn't a goodbye.
    static func pick(_ rowsIn: [Row]) -> Row? {
        let rows = rowsIn.filter { Fuzzy.fold($0.text).count >= 3 }
        if let give = rows.first(where: { has($0.text, GIVE_WORDS) }) { return give }
        return rows.count == 1 && !has(rows[0].text, ["shop"] + BYE_WORDS) ? rows[0] : nil
    }

    private static func failed(_ who: String, _ step: String, _ seen: String, _ say: (String) -> Void, _ how: String = "failed") -> String {
        Screen.screenshot("delivery_fail.png")           // keeps only the newest
        say("WARN delivery_\(how == "failed" ? "failed" : "unsure") npc=\(who) step=\(step) "
            + "seen=\"\(seen.prefixed(160).replacingOccurrences(of: "\"", with: "'"))\"")
        return how
    }

    /// E, then play the talk out: skip its lines, pick the hand-over choice. "done" (ticked in the menu),
    /// "given" (may have gone through), "failed" (clearly not), nil on halt.
    static func talk(_ who: String, _ halt: () -> Bool, _ say: (String) -> Void) -> String? {
        // "Click to skip." shows the whole time the box is up; too small to read here on small windows
        let up = { (s: String) in has(s, "skip") || !Points.talkUp().isEmpty }
        let talking = { () -> String? in let s = dialogue().0; return up(s) ? s : nil }
        var said: String?
        for _ in 0..<2 {                                 // E once more if no talk opened
            Input.tap("e")
            said = Crafter.until(talking, 3.0, halt)
            if said != nil || halt() { break }
        }
        say("delivery_tried npc=\(who)")
        guard var seen = said else {
            return halt() ? nil : failed(who, "prompt", dialogue().0, say)    // off the spot, or no E prompt there
        }
        var last: String?, tried = [String: Int](), gone = 0
        let end = mono() + TALK_MAX_S * Game.LIMIT
        while !halt() {
            let (now, rows) = dialogue()
            gone = up(now) ? 0 : gone + 1
            if gone >= 2 { break }                       // talk over (twice: one bad read isn't the end)
            if gone > 0 {
                Game.paced(0.3)
                continue
            }
            seen = now
            let bye = rows.first { has($0.text, BYE_WORDS) }
            if mono() > end {
                _ = failed(who, "dialogue", "never ended: " + seen, say, "given")
                if let b = bye { Input.click(b.x, b.y, park: false) }
                return "given"
            }
            let steady = last.map { Fuzzy.same(now, $0, cutoff: 0.9) } ?? false   // the small print reads a little differently each time
            last = now
            let at = !rows.isEmpty && steady ? pick(rows) : nil      // choices show once the last line stops typing
            if !rows.isEmpty && steady && ((at == nil && rows.count > 1) || (at != nil && (tried[at!.text] ?? 0) >= 2)) {
                // the hand-over picked twice and back again = item missing; anything else may be done
                let how = at != nil ? "failed" : "given"
                _ = failed(who, "dialogue", seen + " | choices: " + rows.map { $0.text }.joined(separator: " / "), say, how)
                if let b = bye { Input.click(b.x, b.y, park: false) }
                return how
            }
            if let a = at {
                tried[a.text, default: 0] += 1
                say("delivery_choice npc=\(who) picked=\"\(a.text)\" of=\"\(rows.map { $0.text }.joined(separator: " / "))\"")
                Input.click(a.x, a.y, park: false)
                Game.paced(1.0)
            } else {
                Points.click("dialogueSkipDialogue", 0.3)
                if steady { Points.click("dialogueChoice[1 of 1]", 0.3) }     // a lone "..." choice ends the talk; it can't be read
            }
        }
        if halt() { return nil }
        Game.paced(1.0)
        guard let got = menu(halt) else {
            say("WARN delivery_unchecked npc=\(who)")
            return "given"
        }
        if got.1.contains(where: { kind($0) == "delivery" }) {
            say("delivery_done npc=\(who)")
            return "done"
        }
        return failed(who, "give", seen, say, "given")   // talk ended, not ticked: the menu's tick can be missed
    }

    /// Walk to `who`, talk and hand the item over, then reset. talk()'s answer, or nil if the walk is unknown or cut.
    /// `abyssal`: Abyssal Hunter is on, the walk is 1.5x as fast.
    static func deliver(_ who: String, _ halt: () -> Bool, vip: Bool, _ say: (String) -> Void, abyssal: Bool = false) -> String? {
        guard let (route, turn) = TO_NPC[who] else {
            say("WARN delivery_skipped npc=\(who) reason=no_walk")
            return nil
        }
        if !squared(halt) { return nil }
        Game.paced(0.5)
        let events = route.map { legs(abyssal ? 2.0 / 3 : vip ? 1.0 : 1.25, $0) } ?? (vip ? Crafter.STELLA : Crafter.slow(Crafter.STELLA))
        if !Fishing.walk(events, halt) { return nil }
        Game.paced(0.5)
        if turn > 0 { turnOnce(turn, say) }
        let how = talk(who, halt, say)
        if halt() { return nil }
        _ = Fishing.respawn(halt)
        return how ?? "failed"
    }

    static let PUBLIC = "https://www.roblox.com/games/15532962292"
    static let SKILL_KEYS = ["q", "e", "f", "v", "r", "t", "z", "x"]     // the aura skill keys
    static let HUNT_MIN = 30.0           // in all, then back to the private server
    static let SERVER_MIN = 5.0          // per public server: no kill in that time = hop to another
    static let HUNT_LOOK_S = 30.0

    private static func row(_ rows: [Row], _ words: String...) -> Row? { rows.first { has($0.text, words) } }

    /// Menu -> Settings -> Miscellaneous: tick PVP Mode if it's empty, then shut Settings. True once ticked.
    @discardableResult
    static func pvpOn(_ halt: () -> Bool, _ say: (String) -> Void) -> Bool {
        guard let c = Points.box("mainInterfaceCollection"), let i = Points.box("mainInterfaceInventory"), !halt() else { return false }
        let d = i.t - c.t
        let cl = Game.clientBox(0, 0, 1, 1)
        let w = Double(cl.w), h = Double(cl.h)
        let centre = box(Game.clientBox(0.25, 0.2, 0.75, 0.75))
        Input.click(i.cx, i.cy + 3 * d, park: false)     // Menu: three below Inventory
        Game.paced(1.2)
        guard let set = row(Crafter.read(centre), "settings") else {
            say("WARN pvp_no_settings")
            return false
        }
        Input.click(set.x, set.y, park: false)
        Game.paced(1.2)
        let rows = Crafter.read(centre)
        let title = row(rows, "settings"), tab = row(rows, "miscellaneous", "miscel")
        if let t = tab {
            Input.click(t.x, t.y, park: false)
            Game.paced(1.0)
        }
        let pvp = row(Crafter.read(centre), "pvp mode", "pvp")
        var ok = false
        if let p = pvp {
            // tick box spot was set at 2560x1440; may be off at other sizes
            let bx = Int(Double(cl.l) + w / 2 - 0.0278 * h), by = p.y, r = Int(0.0105 * h)
            let tick = { () -> Bool in
                let img = Screen.grab(IBox(bx - r, by - r, bx + r, by + r))
                if img.isEmpty { return false }
                var n = 0
                for j in 0..<img.count where min(img.px[j * 3], img.px[j * 3 + 1], img.px[j * 3 + 2]) > 200 { n += 1 }
                return Double(n) / Double(img.count) > 0.08
            }
            ok = tick()
            if !ok && !halt() {
                Input.click(bx, by, park: false)
                Game.paced(0.8)
                ok = tick()
                say("pvp_turned_on ok=\(ok)")
            }
        }
        say("pvp_check pvp=\(pvp != nil) on=\(ok)")
        if let t = title {                               // Settings' X: right end of its title bar
            Input.click(Int(Double(cl.l) + w / 2 + 0.335 * h), t.y, park: false)
            Game.paced(0.6)
        }
        return ok
    }

    @Locked static var inPublic = false  // in a public server for a hunt: no biome alerts

    static func kills(_ p: (Int, Int)?) -> String { p.map { $0.1 > 0 ? " (\($0.0) of \($0.1) kills)" : "" } ?? "" }

    /// Player Hunt: join a public server with the aura on and keep every skill key going while the camera sweeps.
    /// "done", "dot" (a quest dot the menu can't explain: check the board), "timeout", "stopped" or "join_failed".
    static func huntPlayers(_ halt: @escaping () -> Bool, aura: String?, privateLink: String, _ say: @escaping (String) -> Void,
                            minutes: Double = HUNT_MIN, browser: Bool = false,
                            news: (String, String) -> Void = { _, _ in }) -> String {
        var why = "stopped", worn = false
        let end = mono() + minutes * 60
        lastHunt = (0, nil, privateLink.isEmpty)
        inPublic = true
        defer {
            Input.releaseAll()
            say("hunt_end reason=\(why)")
            lastShot = Game.shotPNG()                    // before leaving the public server
            if !privateLink.isEmpty {
                for go in 1...3 {
                    if halt() { break }                  // Stop: no more server switches
                    if Game.rejoin(privateLink, tell: say, stop: halt, browser: browser, frozen: true) {
                        lastHunt.back = true
                        break
                    }
                    say("WARN hunt_private_rejoin_failed attempt=\(go)/3")
                }
            }
            inPublic = false                             // only once back in the private server
        }
        outer: while !halt() {
            if mono() >= end { why = "timeout"; break }
            if !Game.rejoin(PUBLIC, tell: say, stop: halt, frozen: true) {
                why = halt() ? "stopped" : "join_failed"
                say("WARN hunt_join_failed")
                break
            }
            Game.paced(3.0)
            if let a = aura, !a.isEmpty, !worn {
                worn = Equip.equip(a, halt, say)
                if !worn { say("WARN hunt_aura_not_equipped aura=\"\(a)\"") }
            }
            pvpOn(halt, say)
            var had = huntProgress(halt)
            lastHunt.servers += 1
            lastHunt.progress = had ?? lastHunt.progress
            say("hunt_server progress=\(had.map { "(\($0.0), \($0.1))" } ?? "None")")
            if lastHunt.servers == 1 {
                let wearing = aura.map { $0.isEmpty ? "" : (worn ? ", wearing \($0)" : ", \($0) could not be put on") } ?? ""
                news("Player Hunt started", "Joined a public server" + wearing + kills(had))
            }
            if doneBy(had) { why = "done"; break }
            var hop = mono() + SERVER_MIN * 60, look = mono() + HUNT_LOOK_S
            while !halt() && mono() < end {
                for k in SKILL_KEYS {
                    _ = Input.keyDown(k)
                    rest(0.03)
                    Input.keyUp(k)
                    rest(0.05)
                }
                turnRound(0.15)                          // aim sweeps all the way round every few seconds
                if mono() >= look {
                    look = mono() + HUNT_LOOK_S
                    let got = badge() ? menu(halt) : nil
                    if let g = got, g.1.contains(where: { kind($0) == "player" }) { why = "done"; break outer }
                    // a dot the menu doesn't explain is most likely this hunt: the board tells
                    if let g = got, g.1.isEmpty { why = "dot"; break outer }
                }
                if mono() >= hop {                       // every SERVER_MIN: done? then stay or hop
                    let now = huntProgress(halt)
                    lastHunt.progress = now ?? lastHunt.progress
                    if doneBy(now) { why = "done"; break outer }
                    if let n = now, let h = had, n.0 > h.0 {     // kills here: stay another round
                        say("hunt_stays progress=(\(n.0), \(n.1))")
                        news("Player Hunt: staying", "Got kills in this server" + kills(now))
                        had = now
                        hop = mono() + SERVER_MIN * 60
                        continue
                    }
                    say("hunt_hops progress=\(now.map { "(\($0.0), \($0.1))" } ?? "None")")
                    news("Player Hunt: new server", "No kills here in \(Int(SERVER_MIN)) minutes\(kills(now)), "
                         + "trying another public server")
                    break
                }
            }
        }
        return why
    }

    @Locked static var owed = false      // a board look still owed: it didn't open, or waited for a Grail offer
    @Locked static var waiting = Set<String>()     // biomes the open Resonance quests can be offered in
    @Locked static var lastOpen = [(String, String)]()     // open quests from the last menu that read
    @Locked static var offeredIn = Set<String>()   // biomes offered in since the board last opened: their quest waits there to be claimed
    static var lastRows = [String]()     // the Quests menu's last read lines

    /// Is `now` (the biome the log names) one an open Resonance quest can be offered in?
    static func waitsFor(_ now: String) -> Bool { waiting.contains { Grail.biomeIs(now, $0) } }

    private static func setWaiting(_ open: [(String, String)], _ picked: Set<String>) {
        lastOpen = open
        waiting = picked.contains("resonance")
            ? Set(open.filter { kind($0.0, $0.1) == "resonance" && resWanted($0.0, $0.1) }.compactMap { Grail.biomeFor($0.0, $0.1) }
                .filter { !wasOffered($0) }) : []
    }

    static func wasOffered(_ biome: String?) -> Bool { offeredIn.contains(Grail.squash(biome ?? "")) }

    /// An offer went in: never again for that quest until the board has had the chance to claim it.
    static func offered(_ biome: String) {
        offeredIn.insert(Grail.squash(biome))
        waiting = waiting.filter { !wasOffered($0) }
    }

    /// Walk to the board and work it: (board()'s counts or nil if it never opened, open quests read after).
    /// Stays put when nothing is finished or to drop and every slot is taken, unless `look`.
    static func visit(_ halt: () -> Bool, picked: Set<String>, vip: Bool, _ say: (String) -> Void, drop: [String] = [],
                      look lookIn: Bool = false, dismiss: Bool = false, skip: [String] = [], biomes: [String] = [],
                      fresh: Bool = false) -> ((Int, Int, Int, Int)?, [(String, String)]) {
        let route = vip ? TO_BOARD : TO_BOARD_FREE
        lastShot = nil
        lastDone = ["claim": [], "accept": [], "dismiss": []]
        let look = lookIn || owed || !offeredIn.isEmpty || badge()     // the menu read below clears the dot
        if !fresh && !Fishing.respawn(halt) { return (nil, []) }       // reset first: at the spot the Fishing window covers the menu
        let read = menu(halt)
        let (taken, finished, open) = read ?? (0, [], [])
        if read != nil { setWaiting(open, picked) }
        say("quest_menu active=\(taken) finished=\"\(finished.joined(separator: ", "))\" look=\(look)")
        if read != nil && taken == 0 {                   // what it saw, for reports of quests never done
            say("DEBUG quest_menu_rows rows=\"\(lastRows.joined(separator: " | ").prefixed(400))\"")
        }
        if finished.isEmpty && drop.isEmpty && !look && taken >= MAX_ACTIVE { return ((0, 0, 0, taken), open) }
        owed = true
        if !waiting.isEmpty && waitsFor(Grail.currentBiome()) {     // the Grail first: a short biome ends meanwhile
            say("quest_board_later reason=resonance_biome")
            return (nil, lastOpen)                       // a menu that didn't read this time still names the quest
        }
        var got: (Int, Int, Int, Int)?
        for go in 1...2 {                                // a walk that went off course is walked once more
            if halt() || !squared(halt, fresh: go == 1) { return (nil, open) }     // the first walk starts on the spawn pad already
            Game.paced(0.5)                              // straight after Collection shuts the first key is lost
            if !Fishing.walk(route, halt) { return (nil, open) }
            Game.paced(0.5)
            turnOnce(TURN_S, say)                        // walked in backwards: the board is behind the camera
            for _ in 0..<2 {
                Input.tap("e")
                if Crafter.untilTrue(isOpen, OPEN_S, halt) {
                    got = board(halt, picked, say, taken, finished, drop, look: look, dismiss: dismiss, skip: skip, biomes: biomes)
                    break
                }
            }
            if got != nil { break }
            Screen.screenshot("quest_board_missed.png")
            say("WARN quest_board_missed attempt=\(go)/2")
        }
        owed = got == nil
        if got != nil { offeredIn = [] }
        if got != nil || isOpen() {
            if let g = got, g.0 > 0 { lastShot = Game.shotPNG() }   // the board after claiming
            let c = Game.clientBox(0, 0, 1, 1)
            Input.click(c.cx, Int(Double(c.t) + 0.87 * Double(c.h)), park: false)      // Exit
            Game.paced(1.0)
        }
        let after = menu(halt)                           // also clears the dot an accept leaves
        if let a = after { setWaiting(a.2, picked) }
        if let g = got {
            got = (g.0, g.1, g.2, after?.0 ?? max(0, g.3))   // the menu's own count, not a sum on a misread start
        }
        return (got, after?.2 ?? open)
    }
}
