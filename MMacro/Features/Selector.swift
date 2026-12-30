import Foundation

/// Biome Selector: use it from the Inventory, click the picked biome's Drive, then Confirm (selector.py).
/// Only unlocked Drives are listed, so the Drive is found by name.
enum Selector {
    static let TERM = "biome selector"
    /// (biome, Drive) in list order.
    static let ORDER: [(String, String)] = [("STARFALL", "Radiant Star Drive"), ("HELL", "Infernal Flame Drive"),
                                            ("NULL", "Unknown Void Drive"), ("CORRUPTION", "Corrupt Ruin Drive"),
                                            ("SAND STORM", "Golden Dune Drive"), ("SNOWY", "Chilling Frost Drive"),
                                            ("RAINY", "Abyss Curse Drive"), ("WINDY", "Raging Gale Drive"),
                                            ("HEAVEN", "Angelic Hymn Drive")]
    static let DRIVES: [String: String] = Dictionary(uniqueKeysWithValues: ORDER)
    static let COLOURS: [String: (Int, Int, Int)] = Labels.DRIVES      // each Drive's row border is drawn in it
    static let COLOUR_TOL = 12           // Golden Dune and Angelic Hymn are only 18 apart
    static let EVERY_S = 60.0 * 60
    static let RECHARGE_S = 3600.0       // its "RECHARGING... n%" counts down from an hour
    static let AREA = (0.27, 0.26, 0.73, 0.74)
    static let OPEN_S = 3.5
    static let CONFIRM_S = 1.5
    static let APPLY_S = 9.0
    static let SCROLLS = 3
    static let OCR_ROWS = 700.0
    static let REACH = 0.025
    static let LATE_S = [4.0, 4.0, 4.0]  // more looks after APPLY_S: a laggy server takes longer to shut it

    struct Line { let text: String; let x: Int; let y: Int }

    private static var ref: (IBox, Plane, Int)?     // (screen box, title picture, how far it can move)

    static func squash(_ text: String) -> String { Re.sub("[^a-z]", "", text.lowercased()) }

    /// Row-to-row change of the brightest channel.
    static func edges(_ img: RGBImage) -> Plane {
        var p = Plane(width: img.width, height: img.height)
        for y in 1..<max(1, img.height) {
            for x in 0..<img.width { p[x, y] = Float(abs(img.mx(x, y) - img.mx(x, y - 1))) }
        }
        return p
    }

    /// OCR pieces joined into rows: it reads 'Raging Gale Drive' as 'Raging' and 'GaleDrive'.
    static func rows(_ result: [OCR.Line], _ left: Int = 0, _ top: Int = 0) -> [Line] {
        let pieces = result.map { (x0: $0.left, x1: $0.right, y0: $0.top, y1: $0.bottom, text: $0.text) }
            .sorted { ($0.y0 + $0.y1) / 2 < ($1.y0 + $1.y1) / 2 }
        var out = [(x0: Double, x1: Double, y0: Double, y1: Double, parts: [(Double, String)])]()
        for p in pieces {
            if var row = out.last,
               abs((p.y0 + p.y1) / 2 - (row.y0 + row.y1) / 2) < (p.y1 - p.y0) / 2,
               min(abs(p.x0 - row.x1), abs(row.x0 - p.x1)) < p.y1 - p.y0 {           // Confirm and Cancel stay apart
                row.x0 = min(row.x0, p.x0)
                row.x1 = max(row.x1, p.x1)
                row.parts.append((p.x0, p.text))
                out[out.count - 1] = row
            } else {
                out.append((p.x0, p.x1, p.y0, p.y1, [(p.x0, p.text)]))
            }
        }
        return out.map { r in
            Line(text: r.parts.sorted { $0.0 < $1.0 }.map { $0.1 }.joined(separator: " "),
                 x: left + Int((r.x0 + r.x1) / 2), y: top + Int((r.y0 + r.y1) / 2))
        }
    }

    /// Text rows in the window's area, on screen. Keeps the title's picture to follow the bob.
    static func read(_ want: String? = nil, picked: String? = nil) -> [Line] {
        let box = Game.clientBox(AREA)
        let (l, t, r, b) = (box.l, box.t, box.r, box.b)
        let img = Screen.grab(box)
        if img.isEmpty { return [] }
        let k = max(1.0, OCR_ROWS / Double(img.height))
        let big = k == 1 ? img : img.resized(Int(Double(img.width) * k), Int(Double(img.height) * k))
        let result = OCR.read(big).map {
            OCR.Line(text: $0.text, box: CGRect(x: $0.box.minX / k, y: $0.box.minY / k, width: $0.box.width / k,
                                                height: $0.box.height / k), confidence: $0.confidence)
        }
        let lines = rows(result, l, t)
        ref = nil
        if let title = lines.first(where: { Fuzzy.same($0.text, "biome selector") }) {
            let x = title.x - l, y = title.y - t
            let W = Double(r - l) / 0.46, H = Double(b - t) / 0.48
            let hy = Int(0.02 * H) + 2
            var hx = Int(0.45 * 1.75 * min(0.38 * H, 0.38 * W / 1.75))       // the whole title bar
            hx = min(hx, x, img.width - x)
            if hy <= y && y < img.height - hy && hx > 20 {
                ref = (IBox(l + x - hx, t + y - hy, l + x + hx, t + y + hy), edges(img.crop(x - hx, y - hy, x + hx, y + hy)),
                       Int(REACH * H) + 1)
            }
        }
        return lines
    }

    /// Pixels the window has moved since the last read: where the title's picture is now.
    static func drift() -> Int {
        guard let saved = ref else { return 0 }
        let (box, want, reach) = saved
        let img = Screen.grab(IBox(box.l, box.t - reach, box.r, box.b + reach))
        if img.height != box.h + 2 * reach { return 0 }
        let now = edges(img)
        let n = want.height
        let am = want.mean()
        let a = want.v.map { Double($0) - am }
        var best = 0, score = -2.0
        for s in 0...(2 * reach) {
            let part = now.crop(0, s, now.width, s + n)
            if part.v.count != a.count { continue }
            let cm = part.mean()
            var num = 0.0, aa = 0.0, cc = 0.0
            for i in 0..<a.count {
                let c = Double(part.v[i]) - cm
                num += a[i] * c; aa += a[i] * a[i]; cc += c * c
            }
            let d = (aa * cc).squareRoot()
            let v = d > 0 ? num / d : -1
            if v > score { best = s - reach; score = v }
        }
        return score > 0.4 ? best : 0
    }

    /// The Drive list's screen box at rest, and how far the window can bob.
    static func listBox() -> ((Double, Double, Double, Double), Int) {
        let c = Game.clientBox(0, 0, 1, 1)
        let W = Double(c.w), H = Double(c.h)
        let h = min(0.38 * H, 0.38 * W / 1.75)
        let w = 1.75 * h
        let x0 = Double(c.l) + (W - w) / 2, y0 = Double(c.t) + (H - h) / 2 + 0.087 * h + 0.02 * 0.913 * h
        return ((x0 + 0.01 * w, y0, 0.72 * w, 0.86 * 0.913 * h), Int(REACH * H) + 1)
    }

    /// Screen y of the middle of the box bordered in `colour`, from a fresh grab. nil if not seen.
    static func locate(_ colour: (Int, Int, Int), _ near: Double? = nil, _ cols: (Double, Double)? = nil) -> Double? {
        let ((lx, ly, lw, lh), reach) = listBox()
        let (x0, x1) = cols ?? (lx, lx + lw)
        let top = Int(ly - Double(reach))
        let img = Screen.grab(IBox(Int(x0), top, Int(x1), Int(ly + lh + Double(reach))))
        if img.isEmpty { return nil }
        var full = [Int]()
        for y in 0..<img.height {
            var n = 0
            for x in 0..<img.width {
                let (r, g, b) = img.rgb(x, y)
                if max(abs(r - colour.0), abs(g - colour.1), abs(b - colour.2)) < COLOUR_TOL { n += 1 }
            }
            if Double(n) / Double(img.width) > 0.6 { full.append(y) }
        }
        let lines = full.enumerated().filter { $0.offset == 0 || $0.element - full[$0.offset - 1] > 1 }.map { $0.element }
        var pairs = [(Int, Int)]()
        for a in lines {
            for c in lines where 0.06 * lh <= Double(c - a) && Double(c - a) <= 0.16 * lh { pairs.append((a, c)) }
        }
        guard let first = pairs.first else { return nil }
        let want = near.map { $0 - Double(top) } ?? Double(first.0 + first.1) / 2
        let pick = pairs.min { abs(Double($0.0 + $0.1) / 2 - want) < abs(Double($1.0 + $1.1) / 2 - want) } ?? first
        return Double(top) + Double(pick.0 + pick.1) / 2
    }

    /// Click the `colour`-bordered box nearest y, found again on arrival. Without the colour, follow the title.
    static func press(_ x: Int, _ y: Int, _ colour: (Int, Int, Int), _ cols: (Double, Double)? = nil) -> Bool {
        if locate(colour, Double(y), cols) == nil { return aim(x, y) }
        if Roblox.takeForeground() == nil { return false }
        Input.glide(x, Int(locate(colour, Double(y), cols) ?? Double(y)), settle: 0.05)
        Input.moveTo(x, Int(locate(colour, Double(y), cols) ?? Double(y)), settle: 0.02)
        if !Input.button("left", true) { return false }
        rest(0.03)
        return Input.button("left", false)
    }

    /// Click what was at (x, y) in the last read. The window bobs: measure drift, glide, measure, nudge, press.
    static func aim(_ x: Int, _ y: Int) -> Bool {
        if Roblox.takeForeground() == nil { return false }
        Input.glide(x, y + drift(), settle: 0.05)
        Input.moveTo(x, y + drift(), settle: 0.02)
        if !Input.button("left", true) { return false }
        rest(0.03)
        return Input.button("left", false)
    }

    /// The row that reads as `words` (hover adds [ ]), or nil.
    static func find(_ lines: [Line], _ words: String) -> Line? {
        let want = squash(words)
        var best: Line?, score = 0.0
        for line in lines {
            let r = SequenceMatcher(want, squash(line.text)).ratio()
            if r > score { best = line; score = r }
        }
        return score >= 0.8 ? best : nil
    }

    /// ("recharging", seconds left), ("unstable", nil), ("ready", nil) or (nil, nil) if the window isn't up.
    static func status(_ lines: [Line]) -> (String?, Double?) {
        let text = lines.map { $0.text }.joined(separator: " ").uppercased()
        if let m = Re.search("RECHARG\\w*\\W*(\\d{1,3})\\s*%", text), let n = Int(m[1] ?? "") {
            return ("recharging", max(60, (1 - Double(min(100, n)) / 100.0) * RECHARGE_S))
        }
        if Fuzzy.has(text, "unstable") { return ("unstable", nil) }
        if ["ready", "selector", "drive"].contains(where: { Fuzzy.has(text, $0) }) { return ("ready", nil) }
        return (nil, nil)
    }

    /// Click its X, moved by how far the title sits from its usual spot.
    static func close(_ lines: [Line] = []) {
        guard let b = Points.box("biomeSelectorCloseButton") else { return }
        let x = b.cx, y = b.cy
        var lines = lines
        for _ in 0..<3 {                     // again while it's up: a slow PC can miss a click, and it sits over fishing
            let title = lines.first { Fuzzy.same($0.text, "biome selector") }
            // the window bobs: follow the title as last read, plus its drift since
            _ = aim(x, title.map { Double(abs($0.y - y)) < Double(b.h) * 1.5 ? $0.y : y } ?? y)
            Game.held(0.6)
            lines = read()
            if status(lines).0 == nil { return }
        }
    }

    /// Close the window if it's up (true). Left up, it covers the Inventory and every later item use fails.
    @discardableResult
    static func shut() -> Bool {
        let lines = read()
        if status(lines).0 != nil {
            close(lines)
            return true
        }
        return false
    }

    /// Confirm under "Are you sure?", or nil. That hides the Drive list: with Drives in view it is a misread.
    static func asking(_ lines: [Line]) -> Line? {
        DRIVES.values.filter { find(lines, $0) != nil }.count > 1 ? nil : find(lines, "Confirm")
    }

    /// Click where Cancel sits under "Are you sure?".
    static func cancel() {
        let ((lx, ly, lw, lh), _) = listBox()
        _ = aim(Int(lx + 0.73 * lw), Int(ly + 0.7 * lh))
    }

    static func scroll(_ at: (Int, Int), _ notches: Int) {
        Input.moveTo(at.0, at.1)
        for _ in 0..<abs(notches) {          // one notch at a time, so the end of the list stays in view
            Input.scroll(notches > 0 ? 1 : -1)
            Game.paced(0.05)
        }
    }

    /// Select `biome` (an ORDER key). Returns (outcome, wait): "used", "recharging" (wait = seconds left),
    /// "unstable", "refused", "no drive", "no selector" or "stopped".
    static func use(_ biome: String, _ halt: () -> Bool, _ tell: (String) -> Void) -> (String, Double?) {
        guard let drive = DRIVES[biome], let colour = COLOURS[drive] else { return ("no drive", nil) }
        if shut() { tell("WARN selector_left_open action=close") }      // left up, it covers the Inventory's results
        if !Merchant.useItem(TERM, halt, tell) { return (halt() ? "stopped" : "no selector", nil) }
        var lines = [Line](), state: String?, wait: Double?
        for _ in 0..<3 {
            if !Merchant.nap(OPEN_S, halt) {
                shut()
                return ("stopped", nil)
            }
            lines = read(drive)
            (state, wait) = status(lines)
            if state != nil { break }
        }
        // one misread digit can be off by most of an hour: read until two agree within 72 s, or three
        var waits = state == "recharging" ? [wait ?? 0] : []
        while waits.count > 0 && waits.count < 3 && !(waits.count == 2 && abs(waits[0] - waits[1]) <= 72) {
            if !Merchant.nap(1.0, halt) {
                shut()
                return ("stopped", nil)
            }
            let again = status(read(drive))
            guard again.0 == "recharging", let w = again.1 else { break }
            waits.append(w)
        }
        if !waits.isEmpty { wait = waits.sorted()[waits.count / 2] }      // middle read; of two, the longer
        guard let st = state else {
            let seen = lines.map { $0.text }.joined(separator: " | ").prefixed(200)
            tell("WARN selector_window_missing read=\"\(seen)\"")
            return ("no selector", nil)
        }
        if st != "ready" {
            tell("selector_not_ready state=\(st) wait_s=\(Int(wait ?? 0))")
            close(lines)
            return (st, wait)
        }
        let ((lx, ly, lw, lh), _) = listBox()
        let anyDrive = { (ls: [Line]) in DRIVES.values.contains { find(ls, $0) != nil } }
        if asking(lines) == nil && !anyDrive(lines) {           // opened late: the Drives aren't in yet
            if !Merchant.nap(OPEN_S, halt) {
                shut()
                return ("stopped", nil)
            }
            lines = read(drive)
        }
        if asking(lines) != nil || !anyDrive(lines) {           // an old "Are you sure?" hides the Drives
            tell("WARN selector_confirm_pending action=cancel")
            cancel()
            if !Merchant.nap(CONFIRM_S, halt) {
                shut()
                return ("stopped", nil)
            }
            lines = read(drive)
        }
        var hit = find(lines, drive)
        if hit == nil, let y = locate(colour) {         // OCR missed it but its colour is in view
            hit = Line(text: drive, x: Int(lx + lw / 2), y: Int(y))
        }
        var at: (Int, Int)?
        var seen = lines.map { $0.text }.filter { Fuzzy.has($0, "drive") }
        for step in Array(repeating: 1, count: SCROLLS) + [-3 * SCROLLS] {
            if hit != nil { break }
            let named = lines.filter { Fuzzy.has($0.text, "drive") && !Fuzzy.fold($0.text).hasPrefix("sys") }
            if !named.isEmpty { at = (named[named.count / 2].x, named[named.count / 2].y) }
            guard let spot = at else { break }
            scroll(spot, step)
            if !Merchant.nap(0.6, halt) {
                shut()
                return ("stopped", nil)
            }
            lines = read(drive)
            for t in lines.map({ $0.text }) where Fuzzy.has(t, "drive") && !seen.contains(t) { seen.append(t) }
            hit = find(lines, drive)
            if hit == nil, let y = locate(colour) { hit = Line(text: drive, x: Int(lx + lw / 2), y: Int(y)) }
        }
        guard let h = hit else {
            tell("WARN selector_drive_missing drive=\"\(drive)\" seen=[\(seen.joined(separator: ","))]")
            close(lines)
            return ("no drive", nil)
        }
        if halt() || !press(h.x, h.y, colour) {
            shut()
            return ("stopped", nil)
        }
        let left = (lx + lw * 0.15, lx + lw * 0.49)            // Confirm is the left one of the pair
        var ok: Line?
        var named = [String]()
        for _ in 0..<3 {                                        // slower when the game lags
            if !Merchant.nap(CONFIRM_S, halt) {
                shut()
                return ("stopped", nil)
            }
            lines = read("Confirm", picked: drive)
            named = DRIVES.values.filter { find(lines, $0) != nil }
            ok = asking(lines)
            if ok == nil && named.count < 2 && locate(colour, ly + 0.7 * lh, left) != nil {     // Drive rows share it
                ok = Line(text: "Confirm", x: Int(lx + lw * 0.32), y: Int(ly + 0.7 * lh))
            }
            if ok != nil { break }
            if let again = find(lines, drive), named.count > 1 {       // still the list: clicked too early
                _ = press(again.x, again.y, colour)
            }
        }
        guard let confirm = ok, !named.contains(where: { $0 != drive }) else {
            tell("WARN selector_confirm_missing drive=\"\(drive)\" read=[\(named.joined(separator: ","))] "
                 + "action=\(ok == nil ? "close" : "cancel")")
            if ok != nil {                                      // "Are you sure?" names another Drive
                cancel()
                _ = Merchant.nap(CONFIRM_S, halt)
            }
            close(lines)
            return ("refused", nil)
        }
        _ = press(confirm.x, confirm.y, colour, left)
        var gone = false
        for wait in [APPLY_S] + LATE_S {
            if !Merchant.nap(wait, halt) {
                shut()                                   // a refusal leaves it up
                return ("stopped", nil)
            }
            lines = read(picked: drive)
            if status(lines).0 == nil { gone = true; break }
        }
        if !gone {                                       // a rejected use leaves the window up
            tell("WARN selector_use_refused drive=\"\(drive)\"")
            if asking(lines) != nil {                    // Confirm didn't take: answer it, or it's back next time
                cancel()
                _ = Merchant.nap(CONFIRM_S, halt)
            }
            close(lines)
            return ("refused", nil)
        }
        tell("selector_used biome=\"\(biome.titled)\" drive=\"\(drive)\"")
        return ("used", nil)
    }
}
