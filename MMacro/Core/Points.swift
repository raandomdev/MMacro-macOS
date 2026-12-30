import Foundation

/// Button boxes from GUIPointsData, scaled to the Roblox window (points.py).
enum Points {
    struct Size: Hashable { let w: Int; let h: Int }

    /// Every stored size (cheap: just the keys).
    static let sizeKeys: [Size] = GUIPointsData.SIZES.keys.compactMap { k in
        let parts = k.split(separator: "x").compactMap { Int($0) }
        return parts.count == 2 ? Size(w: parts[0], h: parts[1]) : nil
    }
    private static let sizeSet = Set(sizeKeys)
    private static var parsed = [Size: [String: [Double]]]()
    private static let parseLock = NSLock()

    /// [name: [left, top, width, height]] at one stored size, parsed on first use and kept.
    static func boxes(_ size: Size) -> [String: [Double]]? {
        parseLock.lock()
        defer { parseLock.unlock() }
        if let hit = parsed[size] { return hit }
        guard let text = GUIPointsData.SIZES["\(size.w)x\(size.h)"] else { return nil }
        var out = [String: [Double]]()
        for entry in text.split(separator: "|") {
            guard let colon = entry.lastIndex(of: ":") else { continue }
            out[String(entry[..<colon])] = entry[entry.index(after: colon)...].split(separator: ",").compactMap { Double($0) }
        }
        parsed[size] = out
        return out
    }

    /// The stored size at or within 2 px of `size` (a display scale can round the window a px off), else nil.
    static func storedSize(_ size: Size) -> Size? {
        if sizeSet.contains(size) { return size }
        return sizeKeys.first { abs($0.w - size.w) <= 2 && abs($0.h - size.h) <= 2 }
    }

    static let NAMES: [Size: String] = [Size(w: 2560, h: 1440): "1440p fullscreen", Size(w: 2560, h: 1369): "1440p windowed",
                                        Size(w: 1920, h: 1080): "1080p fullscreen", Size(w: 1920, h: 1009): "1080p windowed",
                                        Size(w: 1366, h: 768): "768p fullscreen", Size(w: 1366, h: 697): "768p windowed"]

    static let WINDOWS = ["auraStorage", "inventory", "dailyRewards"]    // inside a centred window sized by width
    static let TOPBAR = 58.0                                            // Roblox top-bar height, not scaled

    /// Windows with a fixed shape: (left, top, width) on a w x h client.
    static func frame(_ name: String) -> ((Double, Double) -> (Double, Double, Double))? {
        if name.hasPrefix("merchantShop") {
            return { w, h in
                let fw = min(w / 2, h * 1.15)
                return (0.95 * w - fw, h / 2 - fw / 4.6, fw)
            }
        }
        if name.hasPrefix("dialogue") {
            return { w, h in
                let fw = min(w / 2, h * 0.27 * 3.031)
                return (w / 2 - fw / 2, 0.625 * h, fw)
            }
        }
        if name.hasPrefix("dailyShop") {
            return { w, h in
                let fw = min(0.4 * w, 0.4 * h * 1.823)
                return (w / 2 - fw / 2, h / 2 - fw / 3.646, fw)
            }
        }
        return nil
    }

    static func sizes() -> [(Int, Int)] { sizeKeys.map { ($0.w, $0.h) } }

    private static var near = [Size: [Size]](), nearNamed = [String: Size]()      // worked out once per window size
    private static let nearLock = NSLock()

    /// Closest stored size (that has `name`): same shape first, then nearest height.
    static func nearest(_ cw: Int, _ ch: Int, _ name: String? = nil) -> Size {
        let key = Size(w: cw, h: ch), named = "\(cw)x\(ch) \(name ?? "")"
        nearLock.lock()
        defer { nearLock.unlock() }
        if let hit = nearNamed[named] { return hit }
        let ratio = Double(cw) / Double(max(1, ch))
        func byShape() -> [Size] {
            let ranked: [(size: Size, off: Double, dh: Int)] = sizeKeys.map { s in
                let r = Double(s.w) / Double(s.h)
                return (s, (abs(r - ratio) * 100).rounded() / 100, abs(s.h - ch))
            }
            return ranked.sorted { a, b in
                if a.off != b.off { return a.off < b.off }
                if a.dh != b.dh { return a.dh < b.dh }
                return a.size.w != b.size.w ? a.size.w < b.size.w : a.size.h < b.size.h
            }.map { $0.size }
        }
        let order = near[key] ?? byShape()
        if near.count > 8 { near = [:]; nearNamed = [:] }        // a window being dragged goes through many sizes
        near[key] = order
        let best = (name.flatMap { n in order.first { boxes($0)?[n] != nil } }) ?? order.first ?? Size(w: 1920, h: 1080)
        nearNamed[named] = best
        return best
    }

    /// Between the two stored sizes around x; past them, the straight line fitted through all of them.
    private static func lerp(_ xs: [Double], _ ys: [Double], _ x: Double) -> Double {
        let i = xs.firstIndex { $0 >= x } ?? xs.count           // bisect_left
        if i > 0 && i < xs.count {
            return ys[i - 1] + (ys[i] - ys[i - 1]) * (x - xs[i - 1]) / (xs[i] - xs[i - 1])
        }
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for (a, b) in zip(xs, ys) { sxy += (a - mx) * (b - my); sxx += (a - mx) * (a - mx) }
        let slope = sxx > 0 ? sxy / sxx : 0
        return my + slope * (x - mx)
    }

    /// The stored 16:9 sizes, smallest first.
    private static let wide = sizeKeys.filter { abs(Double($0.w) / Double($0.h) - 16.0 / 9.0) < 0.01 }
        .sorted { ($0.w, $0.h) < ($1.w, $1.h) }

    /// The fishing bar at an unstored size. It's placed by width, so plain stretching misses the icon.
    private static func barBox(_ name: String, _ ow: Double, _ oh: Double) -> (Double, Double, Double, Double) {
        let full = wide
        let rows: [(Double, Double, Double, Double, Double, Double)] = full.compactMap { s in
            guard let b = boxes(s)?[name], b.count >= 4 else { return nil }
            return (Double(s.w), Double(s.h), b[0], b[1], b[2], b[3])
        }
        if rows.count < 2 { return (0, 0, 0, 0) }
        let ws = rows.map { $0.0 }
        let bw = lerp(ws, rows.map { $0.4 }, ow)
        let bh = lerp(ws, rows.map { $0.5 }, ow)
        let cx = ow / 2 + lerp(ws, rows.map { $0.2 + $0.4 / 2 - $0.0 / 2 }, ow)
        let cy = 0.797 * oh - lerp(ws, rows.map { 0.797 * $0.1 - $0.3 - $0.5 / 2 }, ow)   // bottom sits at 0.797
        return (cx - bw / 2, cy - bh / 2, bw, bh)
    }

    /// The catch window at an unstored size: centred and not a plain stretch.
    private static func resultBox(_ name: String, _ ow: Double, _ oh: Double, _ size: Size) -> (Double, Double, Double, Double) {
        let width = { (w: Double, h: Double) in min(0.185 * w + 250, 0.8 * (0.185 * h + 250)) }
        guard let b = boxes(size)?[name] else { return (0, 0, 0, 0) }
        let (l, t, bw, bh) = (b[0], b[1], b[2], b[3])
        let k = width(ow, oh) / width(Double(size.w), Double(size.h))
        return (ow / 2 + (l - Double(size.w) / 2) * k, oh / 2 + (t - Double(size.h) / 2) * k, bw * k, bh * k)
    }

    /// Is this window a size with exact stored boxes?
    static func exactSize(_ w: RWindow) -> Bool {
        let c = Roblox.clientRect(w), s = Roblox.windowScale(w)
        return storedSize(Size(w: pyRound(Double(c.w) / s), h: pyRound(Double(c.h) / s))) != nil
    }

    /// (left, top, right, bottom) on screen, moved to where sight found its window, or nil with no Roblox window.
    static func box(_ name: String) -> IBox? {
        guard let b = ruleBox(name) else { return nil }
        guard let by = ButtonSight.seenBy(name), let w = Roblox.window() else { return b }
        let c = Roblox.clientRect(w)
        guard let a = ruleBox(by), let at = ButtonSight.spot(by, c, a) else { return b }
        let k = at[2]
        let cx = Double(c.x) + at[0] * Double(c.w) + Double((b.l + b.r) - (a.l + a.r)) / 2 * k
        let cy = Double(c.y) + at[1] * Double(c.h) + Double((b.t + b.b) - (a.t + a.b)) / 2 * k
        let hw = Double(b.w) / 2 * k, hh = Double(b.h) / 2 * k
        return IBox(pyRound(cx - hw), pyRound(cy - hh), pyRound(cx + hw), pyRound(cy + hh))
    }

    /// The box the size rules give, before sight.
    static func ruleBox(_ name: String) -> IBox? {
        guard let w = Roblox.window() else { return nil }
        let c = Roblox.clientRect(w)
        let x0 = Double(c.x), y0 = Double(c.y), cw = Double(c.w), ch = Double(c.h)
        if c.w <= 0 || c.h <= 0 { return nil }
        let s = Roblox.windowScale(w)
        let raw = Size(w: pyRound(cw / s), h: pyRound(ch / s))        // Roblox layout size, before DPI stretch
        let own = storedSize(raw) ?? raw
        let stored = storedSize(raw) != nil && boxes(own)?[name] != nil      // a size stored before this box was added scales
        var size = stored ? own : nearest(own.w, own.h, name)
        guard let b = boxes(size)?[name], b.count >= 4 else { return nil }
        var (l, t, bw, bh) = (b[0], b[1], b[2], b[3])
        if WINDOWS.contains(where: { name.hasPrefix($0) }) && !stored {
            // that window is half the client wide and keeps its shape, so width sets the scale
            let k = cw / Double(size.w)
            let y = { (v: Double) in y0 + ch / 2 + (v - Double(size.h) / 2) * k }
            return IBox(pyRound(x0 + l * k), pyRound(y(t)), pyRound(x0 + (l + bw) * k), pyRound(y(t + bh)))
        }
        if let f = frame(name), !stored {
            let (fl, ft, fw) = f(Double(size.w), Double(size.h))
            let (ol, ot, ow) = f(cw, ch)
            let k = ow / fw
            return IBox(pyRound(x0 + ol + (l - fl) * k), pyRound(y0 + ot + (t - ft) * k),
                        pyRound(x0 + ol + (l + bw - fl) * k), pyRound(y0 + ot + (t + bh - ft) * k))
        }
        if name.hasPrefix("fishingMinigame") && !stored {
            (l, t, bw, bh) = name.contains("Result") ? resultBox(name, Double(own.w), Double(own.h), size)
                : barBox(name, Double(own.w), Double(own.h))
            size = own
        }
        let sx = cw / Double(size.w), sy = ch / Double(size.h)
        if name.hasPrefix("collection") && !stored {
            // Collection sits below the top bar, which keeps its height
            let bar = TOPBAR * s
            let y = { (v: Double) in pyRound(y0 + bar + (v - TOPBAR) * (ch - bar) / (Double(size.h) - TOPBAR)) }
            return IBox(pyRound(x0 + l * sx), y(t), pyRound(x0 + (l + bw) * sx), y(t + bh))
        }
        return IBox(pyRound(x0 + l * sx), pyRound(y0 + t * sy), pyRound(x0 + (l + bw) * sx), pyRound(y0 + (t + bh) * sy))
    }

    /// Middle of a button. A Calibrator point wins over the stored box.
    static func centre(_ name: String) -> (Int, Int)? {
        let stored = Game.loadPoints()
        for (key, value) in Game.BUILT_IN where value == name {
            if let p = stored[key] { return Game.toScreen(p) }
        }
        ButtonSight.look(name)                       // a bonus: the rule spot still works if sight finds nothing
        guard let b = box(name) else { return nil }
        return (b.cx, b.cy)
    }

    /// Click a button's middle. False if there's no window or Roblox won't come forward.
    @discardableResult
    static func click(_ name: String, _ settle: Double = 0.3, hover: Double? = nil, travel: Double? = nil) -> Bool {
        guard let c = centre(name) else { return false }
        let ok = hover == nil && travel == nil ? Input.click(c.0, c.1, park: false)
            : Input.click(c.0, c.1, park: false, settle: hover ?? 0.05, travel: travel ?? 0.1)
        if !ok { return false }
        Game.paced(settle)
        return true
    }

    static func grab(_ name: String) -> RGBImage? {
        guard let b = box(name) else { return nil }
        return Screen.grab(b)
    }

    /// Where the "green" or "red" dialogue choice is, or nil.
    static func choice(_ colour: String) -> (Int, Int)? {
        guard let b = box("dialogueChoicesFrame") else { return nil }
        let rgb = Screen.grab(b)
        let mask = Mask(rgb) { r, g, bl in
            let (main, a, c) = colour == "green" ? (g, r, bl) : (r, g, bl)
            // red: an orange choice is not Leave
            return main >= 120 && main > a + 40 && main > c + 40 && (colour != "red" || g < bl + 40)
        }
        if mask.sum() < 30 { return nil }
        // biggest patch only, so an aura glow doesn't drag the point off
        let patches = groupBlobs(mask, origin: (b.l, b.t), rowGap: 6, colGap: 12, minArea: 30)
        // buttons are thin outlines; grass or bricks fill far more
        guard let p = patches.first, Double(p.area) <= 0.1 * Double(mask.size) else { return nil }
        return (Int(p.x), Int(p.y))
    }

    /// Both choices showing, green left of red (an aura only ever fakes one colour).
    static func dialogueUp() -> Bool {
        guard let g = choice("green"), let r = choice("red") else { return false }
        return g.0 < r.0
    }

    /// Press Leave until the dialogue's gone. True if there was one.
    /// `skip` clicks "Click to skip" first; only use it with no shop open.
    @discardableResult
    static func leaveDialogue(tries: Int = 3, gap: Double = 0.3, skip: Bool = false) -> Bool {
        var pressed = false
        var finished = false
        for n in 0..<tries {
            guard var at = dialogueUp() ? choice("red") : nil else {
                if pressed { say("dialogue: gone after \(n) go(es)") }
                finished = true
                break
            }
            if skip {
                click("dialogueSkipDialogue", 0.2)
                guard dialogueUp(), let again = choice("red") else {
                    say("dialogue: gone after \"Click to skip\"")
                    return true
                }
                at = again
            }
            say("dialogue: Leave seen at \(at.0),\(at.1) - pressing it (go \(n + 1))")
            Input.click(at.0, at.1, park: false)
            pressed = true
            rest(gap)
        }
        if !finished && pressed && dialogueUp() {
            Paths.ensureAppDir()                         // newest only: shows what looked like a dialogue
            if let png = Game.grabClient().png() { FileManager.default.createFile(atPath: Paths.inApp("dialogue_stuck.png"), contents: png) }
            say("dialogue: Leave still up after \(tries) goes")
        }
        return pressed
    }

    // MARK: talk boxes left up by anybody

    /// The Fishing window shows these where a speaker's name would be.
    private static let BEHIND: Set<String> = ["fishing", "location", "sols", "world", "main", "island"]
    static let BYE = ["leave", "bye", "goodbye", "nevermind", "later", "maybelater", "notnow", "nothanks", "cancel", "close"]

    /// Screen boxes of a talk box's name line and its "Click to skip." line, from its text box; nil if unknown.
    static func talkParts() -> (IBox, IBox)? {
        guard let b = box("dialogueSkipDialogue") else { return nil }
        let h = Double(b.b - b.t) / 0.52                 // the text box is 0.33-0.85 of the talk box's height
        let top = Double(b.t) - 0.33 * h
        return (IBox(b.l, pyRound(top + 0.074 * h), b.r, pyRound(top + 0.274 * h)),
                IBox(b.l, pyRound(top + 0.85 * h), pyRound(Double(b.l) + Double(b.w) * 0.2 / 0.7), pyRound(top + 0.925 * h)))
    }

    /// The speaker's name if a talk box is up (read, not by colour: choiceless ones too), else "".
    static func talkUp() -> String {
        guard let (namePart, holdPart) = talkParts() else { return "" }
        let hold = Screen.grab(holdPart)
        let words = Merchant.readLines(hold.isEmpty ? hold : hold.scaled(2)).joined(separator: " ")
        // every talk box shows "Click to skip."; a name read alone is mostly the Fishing window's title or place line
        if !(Fuzzy.has(words, "skip") || Fuzzy.has(words, "click to skip")) {
            guard choice("red") != nil, Merchant.choices().contains(where: { Fuzzy.same($0.text, "leave") }) else { return "" }
        }
        let name = Re.findall("[A-Za-z']{3,}", Merchant.readLines(Screen.grab(namePart)).joined(separator: " "))
            .filter { !BEHIND.contains(Fuzzy.fold($0)) }.joined(separator: " ")
        return name.isEmpty ? "?" : name
    }

    /// Where the talk choice that only ends the talk is: by its words, else the red one. nil if there isn't one.
    static func wayOut(_ rows: [Selector.Line]) -> (Int, Int)? {
        if let r = rows.first(where: { row in BYE.contains { Fuzzy.same(row.text, $0) } }) { return (r.x, r.y) }
        if Game.rollChoice(Screen.grab(Game.clientBox(0.30, 0.80, 0.70, 0.90))) { return nil }   // may be a rolled aura's Delete
        return choice("red")
    }

    /// Close a talk box left up, whoever it belongs to: skip its lines, then press only the choice that leaves.
    /// An open one covers Fish and blocks every other talk. True if one was up.
    @discardableResult
    static func skipTalk(_ tell: (String) -> Void = { say($0) }, tries: Int = 8, halt: () -> Bool = { false }) -> Bool {
        let name = talkUp()
        guard !name.isEmpty, let b = box("dialogueSkipDialogue") else { return false }
        let at = (pyRound(Double(b.l) + 0.85 * Double(b.w)), (b.t + b.b) / 2)      // its right side, off our Fish button
        for n in 0..<tries {
            if Game.ABORT || halt() { return true }          // no more clicks
            let rows = Merchant.choices()
            if let bye = wayOut(rows) {
                Input.click(bye.0, bye.1, park: false)
            } else if n >= 2 && (rows.isEmpty || (rows.count == 1 && Re.search(Merchant.SHOP, rows[0].text) == nil)) {
                click("dialogueChoice[1 of 1]", 0)           // skipped twice: a lone choice ends it ("..." doesn't read)
            } else {
                Input.click(at.0, at.1, park: false)
            }
            rest(0.7)
            if talkUp().isEmpty {
                tell("talk_skipped name=\"\(name)\" clicks=\(n + 1)")
                return true
            }
        }
        tell("WARN talk_stuck name=\"\(name)\" clicks=\(tries)")
        return true
    }
}
