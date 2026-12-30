import Foundation

/// Daily Quests: open the window from its side button, read the quests, claim the finished ones, shut it (dailyquests.py).
enum DailyQuests {
    struct Quest { let name: String; let done: Int; let goal: Int }
    enum Todo: Equatable { case use(String), craft(String), wait(String), obby }

    static let SHAPE = 1.823                     // the window's width / height; it is centred, at most half the client wide
    static let LIST_TOP = 0.117, LIST_H = 0.828  // the quest list, share of the window height
    static let ROWS = [0.225, 0.445, 0.615, 0.785]    // row middles, share of the list ("Good job today" takes the first or second)
    static let ROW_X = 0.65                      // list middle, share of the window width
    static let CLAIM = (0.15, 0.936)             // Claim Rewards under the left panel
    static let COUNT = "(\\d[\\d,]*)\\s*/\\s*(\\d[\\d,]*)"
    static let NOT_QUESTS = ["daily quest", "refresh in", "good job", "complete all"]
    static var lastRows = [String]()             // what the list read on the last visit, for the log

    /// The quests from the list's text rows: each n / m under its quest's name.
    static func quests(_ rows: [Selector.Line]) -> [Quest] {
        let names = rows.filter { r in
            Re.search(COUNT, r.text) == nil && Re.search("[a-z]{3}", r.text.lowercased()) != nil
                && !NOT_QUESTS.contains { Fuzzy.fold(r.text).contains(Fuzzy.fold($0)) }
        }
        var out = [Quest]()
        for r in rows {
            guard let m = Re.search(COUNT, r.text), let above = names.filter({ $0.y < r.y }).max(by: { $0.y < $1.y }),
                  !out.contains(where: { $0.name == above.text }) else { continue }
            let num = { (i: Int) in Int((m[i] ?? "").replacingOccurrences(of: ",", with: "")) ?? 0 }
            // "Use 5 ..." with 0/5 misread as 0/50: the smaller one
            out.append(Quest(name: above.text, done: num(1), goal: min(num(2), goalIn(above.text) ?? num(2))))
        }
        return out
    }

    /// The number in a quest name ("Use 10 Lucky Potion" -> 10), also when 10 reads as "iO", 5 as "S" or the space
    /// after it is lost; nil if there is none. A tier like II is not one.
    static func goalIn(_ name: String) -> Int? {
        guard let m = Re.search("\\d[\\d,oO]*|[iIl|][oO0]+(?![a-z])|\\bS\\b", name) else { return nil }
        let map: [Character: Character] = ["o": "0", "O": "0", "i": "1", "I": "1", "l": "1", "|": "1", "S": "5"]
        let n = Int(String(m.whole.filter { $0 != "," }.map { map[$0] ?? $0 })) ?? 0
        return n > 0 ? n : nil
    }

    /// What MMacro does for a quest; nil = it gets done by playing (fishing, rolling, time, biomes) or MMacro can't.
    static func task(_ name: String) -> Todo? {
        let f = Fuzzy.fold(name)
        let on = { (words: String...) in words.allSatisfy { f.contains(Fuzzy.fold($0)) } }
        let potion = on("lucky") ? "Lucky Potion" : on("speed") ? "Speed Potion" : nil
        if let p = potion, f.hasPrefix(Fuzzy.fold("use")) { return .use(p) }
        if let p = potion, f.hasPrefix(Fuzzy.fold("collect")) { return .wait(p) }     // the Auto collector picks them up
        if on("obby") { return .obby }
        if on("craft", "fortune") { return .craft("Fortune Potion II") }
        if on("craft", "haste") { return .craft("Haste Potion I") }
        return nil
    }

    /// (left, top, width, height) of the Daily Quests window on screen.
    static func window() -> (Double, Double, Double, Double) {
        let c = Game.clientBox(0, 0, 1, 1)
        let w = min(0.5 * Double(c.w), 0.55 * Double(c.h) * SHAPE), h = w / SHAPE
        return (Double(c.l) + (Double(c.w) - w) / 2, Double(c.t) + (Double(c.h) - h) / 2, w, h)
    }

    static func at(_ fx: Double, _ fy: Double) -> (Int, Int) {
        let (l, t, w, h) = window()
        return (Int(l + fx * w), Int(t + fy * h))
    }

    /// Is the Daily Quests window open? (its title reads)
    static func up() -> Bool {
        let (l, t, w, h) = window()
        return Fuzzy.has(Crafter.read((l, t, l + w, t + 0.08 * h)).map { $0.text }.joined(separator: " "), "daily quests")
    }

    /// How full the progress bar under the quest name at screen y is (1.0 when its tick shows). The count text covers
    /// the bar's middle, so a fill that reaches the right part counts the middle as full.
    static func doneShare(_ y: Int) -> Double {
        let (l, t, w, h) = window()
        _ = t
        let r = 0.012 * w, cx = l + 0.948 * w, cy = Double(y) - 0.005 * h
        let tick = Screen.grab(IBox(Int(cx - r), Int(cy - r), Int(cx + r), Int(cy + r)))
        var on = 0
        for i in 0..<tick.count where max(tick.px[i * 3], tick.px[i * 3 + 1], tick.px[i * 3 + 2]) > 150 { on += 1 }
        if tick.count > 0 && Double(on) / Double(tick.count) > 0.08 { return 1 }
        let bar = Screen.grab(IBox(Int(l + 0.34 * w), Int(Double(y) + 0.047 * h), Int(l + 0.96 * w), Int(Double(y) + 0.055 * h) + 1))
        if bar.isEmpty { return 0 }
        let n = bar.width
        let lit = (0..<n).map { x in (0..<bar.height).filter { bar.mx(x, $0) > 60 }.count * 2 > bar.height }
        let right = lit[Int(0.55 * Double(n))...].filter { $0 }.count
        let left = lit[..<Int(0.45 * Double(n))].filter { $0 }.count
        return (right > 0 ? 0.55 * Double(n) + Double(right) : Double(left)) / Double(n)
    }

    /// Open the window, read the quests, pick each and press Claim Rewards (a quest not done yet ignores it), shut it.
    /// The quests as read before claiming, or nil if the window never opened.
    static func visit(_ halt: () -> Bool, _ say: (String) -> Void) -> [Quest]? {
        guard let b = QuestBoard.questsBox(2), !halt() else { return nil }
        var shown = false
        for _ in 0..<2 {                                 // a click lost to lag: click once more
            Input.click(b.cx, b.cy, park: false)
            Game.paced(1.5)
            shown = up()
            if shown || halt() { break }
        }
        if !shown {
            say("WARN daily_quests_not_open")
            return nil
        }
        let (l, t, w, h) = window()
        let rows = Crafter.read((l + 0.305 * w, t + LIST_TOP * h, l + 0.995 * w, t + 0.95 * h))
        lastRows = rows.map { $0.text }
        var found = quests(rows)
        for r in rows {                                  // counts too small to read: the bar under the name
            guard let todo = task(r.text), !found.contains(where: { $0.name == r.text }) else { continue }
            var goal = goalIn(r.text) ?? 5               // no number read: a goal too low would stop short of it
            if goalIn(r.text) == nil {
                if case .craft = todo { goal = 1 }
                if todo == .use("Lucky Potion") || todo == .wait("Lucky Potion") { goal = 10 }
            }
            found.append(Quest(name: r.text, done: pyRound(doneShare(r.y) * Double(goal)), goal: goal))
        }
        say("daily_quests_open quests=\"\(found.map { "\($0.name) \($0.done)/\($0.goal)" }.joined(separator: " | "))\" "
            + "rows=\"\(lastRows.joined(separator: " | "))\"")
        for f in ROWS {
            if halt() { break }
            let row = at(ROW_X, LIST_TOP + LIST_H * f), claim = at(CLAIM.0, CLAIM.1)
            Input.click(row.0, row.1, park: false)
            Game.paced(0.4)
            Input.click(claim.0, claim.1, park: false)
            Game.paced(1.0)                              // a claim in flight ignores the next pick
        }
        var shut = false
        for _ in 0..<2 {                                 // the side button shuts it again
            Input.click(b.cx, b.cy, park: false)
            Game.paced(0.8)
            if !up() { shut = true; break }
        }
        if !shut { say("WARN daily_quests_still_open") }
        return found
    }
}
