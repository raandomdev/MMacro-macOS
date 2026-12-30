import Foundation

/// Auto fishing: cast, wait for the bite, reel by the bar colour, close the catch, repeat (fishing.py).
enum Fishing {
    typealias Route = [(Double, String, String)]

    // VIP: spawn -> Captain Flarg (ends on E), then shop -> fishing spot
    static let TO_SHOP: Route = [(0.0, "down", "w"), (0.7, "down", "a"), (5.2, "up", "w"), (5.2, "up", "a"),
                                 (5.3, "down", "w"), (6.4, "up", "w"), (6.7, "down", "s"), (6.9, "up", "s"),
                                 (7.1, "down", " "), (7.125, "down", "w"), (8.325, "up", " "), (8.525, "up", "w"),
                                 (8.825, "down", "e"), (9.125, "up", "e")]
    static let TO_SPOT: Route = [(0.0, "down", "a"), (3.0, "up", "a"), (3.0, "down", "w"), (5.3, "up", "w")]
    // same two walks without VIP
    static let TO_SHOP_FREE: Route = [(0.0, "down", "w"), (0.875, "down", "a"), (6.725, "up", "w"), (6.725, "up", "a"),
                                      (6.825, "down", "w"), (8.2, "up", "w"), (8.5, "down", "s"), (8.75, "up", "s"),
                                      (8.95, "down", " "), (8.975, "down", "w"), (10.175, "up", " "), (10.725, "up", "w"),
                                      (11.025, "down", "e"), (11.325, "up", "e")]
    static let TO_SPOT_FREE: Route = [(0.0, "down", "a"), (3.75, "up", "a"), (3.75, "down", "w"), (6.625, "up", "w")]

    static let ZOOM_OUT_S = 1.5, ZOOM_TOPUP_S = 0.3
    static let BITE_WHITE = 200, BITE_CAP = 244
    static let BITE_POLL_S = 0.05
    static let DRY_CASTS = 2
    static let REEL_S = 9.0
    static let THIN = 20.0 / 405.0
    static let RUN_TOL = 20
    static let NO_BITE_S = 30.0
    static let LOST_S = 1.5                  // bar colour gone this long: click slow and safe
    static let NEXT_PX = 6                   // looked at just left of the zone: fill or empty bar
    static let FILL_MIN = 130.0
    static let REEL_MIN_S = 1.0
    static let BAR_SHOWS_S = 1.5
    static let GONE_LOOKS = 3
    static let CLOSE_WAIT_S = 0.2
    static let X_SHOWS_S = 2.5
    static let SEE_CAST_S = 2.0
    static let LOST_RUN = 5
    static let SEE_CATCH_S = 5.0
    static let SEE_SHUT_S = 1.5
    static let TRIES = 3
    static let TALK_WAIT_S = 2.0
    static let SHOP_TRIPS = 3
    static let ALIGN_REJOIN = 3
    static let SELL_CLOSE_S = 1.0
    static let SELL_MAX = 100
    static let SHOW_S = 0.2                  // an empty first slot is read again for this long
    static let CONFIRM_S = [1.5, 1.5, 3.0]   // for Sell Confirm to show, each try
    static let SELL_HOVER_S = 0.05           // a sale's first clicks are quick, a retry goes at the normal speed
    static let SELL_TRAVEL_S = 0.05
    static let SELL_LOOK_S = 0.02
    static let SELL_DONE_S = 3.0             // for a sale to go through: the shop is dimmed and takes no clicks till then
    static let ARRIVE_LOOK_S = 0.1           // how often the walk to the spot looks for the Fish button
    static let ARRIVE_FROM = 0.8             // looks only in the walk's last fifth: the button also flashes up on the way
    static let SELL_STALL_S = 120.0          // a selling step stuck this long leaves the shop
    static let FISH_BUTTON_S = 3.0           // after a catch the Fish button is back by then; else the failsafe
    // Captain Flarg's shop buttons (gui_points), "sellsFor" is the strip between the picked fish and Sell All
    static let BUY_TAB = "fishingShopBuyTab"
    static let BUY_GRID = "fishingShopBuyPageFrame"
    static let PRODUCT_NAME = "fishingShopBuyProductName"
    static let SELLS_FOR = "sellsFor"
    static let PURCHASE = "fishingShopBuyPurchaseButton"
    static let HEADER = "fishingShopBuyConfirmHeader"
    static let SELL_YES = "fishingShopSellConfirmSellButton"
    static let AMOUNT_BOX = "fishingShopBuyConfirmAmountBox"
    static let AMOUNT_TEXT = "fishingShopBuyConfirmAmountLabel"
    static let CONFIRM = "fishingShopBuyConfirmButton"
    static let PRICE = CONFIRM
    static let POPUP_X = "fishingShopBuyConfirmCloseButton"
    static let FISH_POINTS = "fishingShopCurrencyText"
    static let SLOT = "fishingShopBuyItem[1,1]"
    static let BUY_WAIT_S = 5.0

    static func press(_ key: String, hold: Double = 0.05) {
        Input.keyDown(key)
        rest(hold)
        Input.keyUp(key)
    }

    static func nap(_ seconds: Double, _ halt: () -> Bool) -> Bool {
        let end = mono() + seconds * Game.LIMIT
        while mono() < end {
            if halt() { return false }
            rest(0.01)
        }
        return !halt()
    }

    enum Walked { case cut, done, arrived }

    @discardableResult
    static func walk(_ route: Route, _ halt: () -> Bool) -> Bool { walk(route, halt, nil) != .cut }

    /// Hold the keys on time. With `arrived`, let go once it's true twice in a row near the end: returns .arrived.
    static func walk(_ route: Route, _ halt: () -> Bool, _ arrived: (() -> Bool)?) -> Walked {
        var held = Set<String>(), last = 0.0, seen = 0
        var look = mono() + ARRIVE_FROM * (route.map { $0.0 }.max() ?? 0)
        defer { for key in held { Input.keyUp(key) } }
        for (t, how, key) in route {
            let end = mono() + t - last
            while mono() < end {
                if halt() { return .cut }
                let now = mono()
                if let there = arrived, !held.isEmpty, look <= now, now < end - 0.15 {     // a look never delays a key
                    look = now + ARRIVE_LOOK_S
                    seen = there() ? seen + 1 : 0
                    if seen >= 2 { return halt() ? .cut : .arrived }
                }
                rest(0.005)
            }
            if how == "down" {
                Input.keyDown(key)
                held.insert(key)
            } else {
                Input.keyUp(key)
                held.remove(key)
            }
            last = t
        }
        return halt() ? .cut : .done
    }

    static let RESPAWNED_S = 3.0

    static func respawn(_ halt: () -> Bool) -> Bool {
        if halt() || Roblox.takeForeground() == nil { return false }        // halted: no Esc, or its menu stays open
        for (key, wait) in [("esc", 1.25), ("r", 0.75)] {     // once begun only Stop cuts it: the menu would stay up
            press(key)
            if !nap(wait, { Game.ABORT }) { return false }
        }
        press("enter")
        if !nap(RESPAWNED_S, halt) { return false }
        Points.skipTalk(halt: halt)              // a talk box outlives the reset and blocks what comes next
        return !halt()
    }

    static func pixel(_ xy: (Int, Int)) -> (Int, Int, Int) {
        let img = Screen.grab(IBox(xy.0, xy.1, xy.0 + 1, xy.1 + 1))
        return img.isEmpty ? (0, 0, 0) : img.rgb(0, 0)
    }

    /// White bite flash, dark backdrop, or the grey fade-in: not a real bar colour.
    static func badColour(_ c: (Int, Int, Int)) -> Bool {
        let lo = min(c.0, c.1, c.2), hi = max(c.0, c.1, c.2)
        return lo >= 245 || hi < 100 || hi - lo < 30
    }

    /// 3x3 majority vote: the see-through bar gets speckled, straight edges survive.
    static func majority(_ m: Mask) -> Mask {
        let w = m.width, h = m.height
        var out = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var n = 0
                for dy in -1...1 {
                    let yy = min(max(0, y + dy), h - 1)
                    for dx in -1...1 where m[min(max(0, x + dx), w - 1), yy] { n += 1 }
                }
                out[y * w + x] = n >= 5
            }
        }
        return Mask(width: w, height: h, v: out)
    }

    /// (width, left x) of the longest run of the bar colour on any row, or nil if it's not there.
    static func runSpan(_ rgb: RGBImage, _ colour: (Int, Int, Int)) -> (Int, Int)? {
        if rgb.isEmpty { return nil }
        func diff(_ i: Int) -> Int {
            max(abs(Int(rgb.px[i * 3]) - colour.0), abs(Int(rgb.px[i * 3 + 1]) - colour.1), abs(Int(rgb.px[i * 3 + 2]) - colour.2))
        }
        let near = Mask(width: rgb.width, height: rgb.height, v: (0..<rgb.count).map { diff($0) <= RUN_TOL })
        let run = majority(near)
        if run.sum() < 6 { return nil }
        var best = (0, 0)
        for y in 0..<run.height {
            var cur = 0, start = 0
            var rowBest = (0, 0)
            for x in 0..<run.width {
                if run[x, y] {
                    if cur == 0 { start = x }
                    cur += 1
                    if cur > rowBest.0 { rowBest = (cur, start) }
                } else {
                    cur = 0
                }
            }
            if rowBest.0 > best.0 || (rowBest.0 == best.0 && rowBest.1 > best.1) { best = rowBest }
        }
        return best
    }

    static func runWidth(_ rgb: RGBImage, _ colour: (Int, Int, Int)) -> Int? { runSpan(rgb, colour)?.0 }

    /// Just left of a run: the fill (bright) or the empty bar (dark)? nil at the bar's left end.
    static func leftOf(_ rgb: RGBImage, _ x: Int) -> String? {
        if x < NEXT_PX + 2 { return nil }
        var sum = 0.0, n = 0
        for y in 0..<rgb.height {
            for xx in (x - NEXT_PX - 2)..<(x - 2) { sum += Double(rgb.mx(xx, y)); n += 1 }
        }
        return n > 0 && sum / Double(n) >= FILL_MIN ? "fill" : "empty"
    }

    /// Per-channel median of the strip just left of x (the fill's colour).
    static func leftColour(_ rgb: RGBImage, _ x: Int) -> (Int, Int, Int) {
        var r = [Int](), g = [Int](), b = [Int]()
        for y in 0..<rgb.height {
            for xx in max(0, x - NEXT_PX - 2)..<max(0, x - 2) {
                let p = rgb.rgb(xx, y)
                r.append(p.0); g.append(p.1); b.append(p.2)
            }
        }
        func med(_ v: [Int]) -> Int {
            let s = v.sorted()
            if s.isEmpty { return 0 }
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        return (med(r), med(g), med(b))
    }

    /// The bar between its two light outline lines, looked for a few px around the box; the box itself if unseen.
    static func barRows(_ bar: IBox) -> IBox {
        let pad = max(4, bar.h / 2)
        let img = Screen.grab(IBox(bar.l, bar.t - pad, bar.r, bar.b + pad))
        if img.isEmpty { return bar }
        var on = [Int]()
        for y in 0..<img.height {
            var n = 0
            for x in 0..<img.width where img.mn(x, y) >= 110 { n += 1 }
            if Double(n) / Double(img.width) >= 0.9 { on.append(y) }
        }
        guard let first = on.first, let last = on.last, on.count >= 2 else { return bar }
        let span = Double(last - first), h = Double(bar.h)
        if span < 0.6 * h || span > 1.5 * h { return bar }
        let top = bar.t - pad
        return IBox(bar.l, top + first + 1, bar.r, top + last)
    }

    /// The bar's colour over the success zone at the start: the commonest real colour, once two looks agree.
    static func sample(_ bar: IBox, _ halt: () -> Bool) -> (Int, Int, Int)? {
        let x0 = bar.l + floorDiv(bar.w * 186, 405), x1 = bar.l + floorDiv(bar.w * 206, 405)
        var last: (Int, Int, Int)?
        for _ in 0..<60 {
            let img = Screen.grab(IBox(x0, bar.t, x1, bar.b))
            var px = [(Int, Int, Int)]()
            for i in 0..<img.count {
                let r = Int(img.px[i * 3]), g = Int(img.px[i * 3 + 1]), b = Int(img.px[i * 3 + 2])
                let hi = max(r, g, b), lo = min(r, g, b)
                if lo < 200 && hi >= 100 && hi - lo >= 30 { px.append((r, g, b)) }
            }
            var c: (Int, Int, Int)?
            if px.count >= 20 {
                // bucket by 12s, average the fullest bucket
                var groups = [Int: [(Int, Int, Int)]]()
                for p in px { groups[(p.0 / 12) << 16 | (p.1 / 12) << 8 | (p.2 / 12), default: []].append(p) }
                if let top = groups.values.max(by: { $0.count < $1.count }) {
                    let n = top.count
                    c = (top.reduce(0) { $0 + $1.0 } / n, top.reduce(0) { $0 + $1.1 } / n, top.reduce(0) { $0 + $1.2 } / n)
                }
            }
            if let c = c, let l = last, max(abs(c.0 - l.0), abs(c.1 - l.1), abs(c.2 - l.2)) <= 8 { return c }
            if halt() { break }
            last = c
            rest(0.02)
        }
        return last
    }

    static func fastClick() {
        Input.button("left", true)
        rest(0.01)
        Input.button("left", false)
    }

    enum Cast { case failed, done, full, gone }

    static func cast(_ halt: () -> Bool, _ zoom: Double = ZOOM_OUT_S, _ fullCheck: Bool = true) -> Cast {
        if Roblox.takeForeground() == nil { return .failed }
        Input.keyDown("o")
        let zoomed = nap(zoom, halt)
        Input.keyUp("o")
        if !zoomed { return .failed }
        Points.leaveDialogue(tries: 2, skip: true)          // a leftover dialogue covers Fish
        if waitState({ $0 != nil }, 1.0, halt) == nil {     // no fishing window: not at the spot
            return halt() ? .failed : .gone
        }
        for go in 1...TRIES {
            if ["catch", "failed"].contains(windowState() ?? "") {      // a late catch window sits over Fish
                fclick("fishingMinigameResultCloseButton")
            }
            if !fclick("fishingMinigameFishButton", 0.1) { return .failed }
            let st = waitState({ !["fish", "catch", "failed"].contains($0 ?? "") }, SEE_CAST_S, halt)
            if !["fish", "catch", "failed"].contains(st ?? "") {
                return halt() ? .failed : .done              // cast, already biting, or unreadable: carry on
            }
            if go == 1 && st == "fish" && fullCheck && bagFull() { return .full }
            say("WARN cast_not_taken attempt=\(go)/\(TRIES)")
            fclick("fishingMinigameResultCloseButton")
        }
        return halt() ? .failed : .done
    }

    /// The red 'Cannot Fish / not enough inventory space' note, bottom right.
    static func bagFull() -> Bool {
        guard let w = Roblox.window() else { return false }
        let c = Roblox.clientRect(w)
        let img = Screen.grab(IBox(c.x + c.w / 2, c.y + c.h / 2, c.x + c.w, c.y + c.h))
        var xs = [Int](), ys = [Int]()
        for y in 0..<img.height {
            for x in 0..<img.width {
                let (r, g, b) = img.rgb(x, y)
                if r >= 200 && r > g + 90 && r > b + 90 { xs.append(x); ys.append(y) }
            }
        }
        if xs.count < 40 { return false }
        let crop = img.crop(max(0, xs.min()! - 10), max(0, ys.min()! - 10), xs.max()! + 10, ys.max()! + 10)
        if Labels.cannotFish(crop, c.w, c.h) == false { return false }   // a cheap no; a yes is read (other red notes)
        let text = Merchant.readLines(crop).joined()
        return Fuzzy.has(text, "cannot fish") || Fuzzy.has(text, "inventory space")
    }

    static func iconLevel() -> Int {
        guard let icon = fcentre("fishingMinigameIcon") else { return 0 }
        let p = pixel(icon)
        return min(p.0, p.1, p.2)
    }

    static func cutoff(_ idle: Int) -> Int { min(BITE_CAP, max(BITE_WHITE, idle + 30)) }

    static var peak = 0                      // brightest since the cast, for the log
    static var dipped = false

    /// True once the icon lights up after being dark since the cast, or the catch bar shows.
    static func bitten(_ within: Double, _ halt: () -> Bool, _ idle: Int = 0) -> Bool {
        guard let icon = fcentre("fishingMinigameIcon") else { return false }
        Background.waiting()                         // watching for the bite: your app can come back meanwhile
        let white = cutoff(idle)
        let end = mono() + within
        while mono() < end && !halt() {
            let p = pixel(icon)
            let level = min(p.0, p.1, p.2)
            peak = max(peak, level)
            if level < white {
                dipped = true
            } else if dipped {
                return true
            }
            if catchBarUp(new: true) == true { return true }     // some sizes only flash the icon
            rest(BITE_POLL_S)
        }
        return false
    }

    static func share(_ rgb: RGBImage, _ colour: String) -> Double {
        if rgb.isEmpty { return 0 }
        var n = 0
        for i in 0..<rgb.count {
            let r = Int(rgb.px[i * 3]), g = Int(rgb.px[i * 3 + 1]), b = Int(rgb.px[i * 3 + 2])
            let hit: Bool
            switch colour {
            case "blue": hit = b >= 140 && b > r + 30 && b > g + 30
            case "red": hit = r >= 140 && r > g + 50 && r > b + 20
            case "text":
                let hi = max(r, g, b), lo = min(r, g, b)
                hit = lo >= 225 || (hi >= 180 && hi - lo >= 90)
            case "dark": hit = max(r, g, b) <= 120
            default: hit = min(r, g, b) >= 225
            }
            if hit { n += 1 }
        }
        return Double(n) / Double(rgb.count)
    }

    static var bugged = false                // the fishing window is sometimes centred, moving its buttons up

    /// Vertical offset of the bugged (centred) window, or 0.
    static func shift(_ on: Bool) -> Int {
        if !on { return 0 }
        guard let w = Roblox.window(), let root = Points.box("fishingMinigamePromptWindowRoot") else { return 0 }
        let c = Roblox.clientRect(w)
        return pyRound(Double(c.y) + Double(c.h) / 2 - Double(root.t + root.b) / 2)
    }

    static func fbox(_ name: String, _ on: Bool? = nil) -> IBox? {
        guard let b = Points.box(name) else { return nil }
        let dy = shift(on ?? bugged)
        return IBox(b.l, b.t + dy, b.r, b.b + dy)
    }

    static func fcentre(_ name: String) -> (Int, Int)? {
        guard let c = Points.centre(name) else { return nil }
        let dy = name.hasPrefix("fishingMinigameResult") ? 0 : shift(bugged)     // the catch window never moves
        return (c.0, c.1 + dy)
    }

    /// Click where the button is now. The catch X also clicks the bugged window's X.
    @discardableResult
    static func fclick(_ name: String, _ settle: Double = 0.3) -> Bool {
        if name != "fishingMinigameResultCloseButton" {
            guard let c = fcentre(name), Input.click(c.0, c.1, park: false) else { return false }
            Game.paced(settle)
            return true
        }
        if !Points.click(name, 0) { return false }
        if let root = fbox("fishingMinigamePromptWindowRoot", true), let w = Roblox.window() {
            let k = Double(Roblox.clientRect(w).h) / 1080
            Input.click(pyRound(Double(root.r) - 8 * k), pyRound(Double(root.t) + 9 * k), park: false, settle: 0)
        }
        Game.paced(settle)
        return true
    }

    private static func buttonState(_ on: Bool) -> String? {
        guard let btn = fbox("fishingMinigameFishButton", on) else { return nil }
        let rgb = Screen.grab(btn)
        if share(rgb, "dark") < 0.6 { return nil }       // the button is dark inside; blue snow or sky is not
        let blue = share(rgb, "blue"), red = share(rgb, "red")
        if blue >= 0.02 && red < 0.005 { return "fish" }
        if red >= 0.02 && blue < 0.005 { return "line" }
        return nil
    }

    /// The centred window has a white top edge over a dark body; a blue aura or sea has neither.
    private static func centredEdge() -> Bool {
        guard let root = fbox("fishingMinigamePromptWindowRoot", true) else { return false }
        let cut = root.w / 10
        let rows = Screen.grab(IBox(root.l + cut, root.t - 4, root.r - cut, root.t + 8))
        if rows.height != 12 || rows.width == 0 { return false }
        var light = [Double]()
        for y in 0..<12 {
            var n = 0
            for x in 0..<rows.width where rows.mn(x, y) >= 120 { n += 1 }
            light.append(Double(n) / Double(rows.width))
        }
        return light[..<7].max()! >= 0.9 && light[7...].max()! <= 0.3
    }

    /// The catch window's X shows, on its dark body (not a white sky).
    static func xUp() -> Bool {
        guard let x = Points.box("fishingMinigameResultCloseIcon") else { return false }
        let shot = Screen.grab(x)
        if shot.isEmpty { return false }
        var white = 0
        for i in 0..<shot.count where min(shot.px[i * 3], shot.px[i * 3 + 1], shot.px[i * 3 + 2]) >= 200 { white += 1 }
        return Double(white) / Double(shot.count) >= 0.03 && share(shot, "dark") >= 0.5   // thin, soft white in small windows
    }

    /// "catch" or "failed" while the catch window is up, else nil.
    static func resultState() -> String? {
        guard let head = Points.box("fishingMinigameResultHeaderLabel"), xUp() else { return nil }
        let top = Screen.grab(head)
        if top.isEmpty { return nil }
        if share(top, "red") >= 0.05 { return "failed" }
        var pale = 0                                    // colour varies by fish, junk is grey
        for i in 0..<top.count where min(top.px[i * 3], top.px[i * 3 + 1], top.px[i * 3 + 2]) >= 130 { pale += 1 }
        return share(top, "text") >= 0.03 || Double(pale) / Double(top.count) >= 0.12 ? "catch" : nil
    }

    static func onSpot() -> Bool { windowState() == "fish" }

    /// "catch", "failed", "fish", "line" or nil if unsure. nil never clicks.
    static func windowState() -> String? {
        if let st = resultState() { return st }
        for on in [false, true] {                        // normal spot first so one odd read can't stick
            if let st = buttonState(on), !on || centredEdge() {
                if on != bugged {
                    bugged = on
                    say("window_moved centred=\(on)")
                }
                return st
            }
        }
        return nil
    }

    /// Wait for a state (or a test on one). Returns the last state seen. nil only counts after a few looks in a row.
    static func waitState(_ test: (String?) -> Bool, _ seconds: Double, _ halt: () -> Bool) -> String? {
        let end = mono() + seconds * Game.LIMIT
        var st: String?, blank = 0
        while mono() < end && !halt() {
            st = windowState()
            blank = st == nil ? blank + 1 : 0
            if test(st) && (st != nil || blank >= 3) { return st }
            rest(0.1)
        }
        return st
    }

    static func waitState(_ want: String, _ seconds: Double, _ halt: () -> Bool) -> String? {
        waitState({ $0 == want }, seconds, halt)
    }

    /// Catch bar showing? Its outline is a long straight light line. nil if unknown.
    /// `new` also wants it still empty inside (darker than its lines), so a finished bar doesn't count.
    static func catchBarUp(new: Bool = false) -> Bool? {
        guard let b = fbox("fishingMinigameCatchBarOuter") else { return nil }
        let pad = max(3, b.h)                                // windowed Roblox draws it a few px off
        let rgb = Screen.grab(IBox(b.l, b.t - pad, b.r, b.b + pad))
        if rgb.width == 0 { return false }
        var on = [Int]()
        for y in 0..<rgb.height {
            var n = 0
            for x in 0..<rgb.width where rgb.mn(x, y) >= 120 { n += 1 }
            if Double(n) / Double(rgb.width) >= 0.9 { on.append(y) }
        }
        guard let first = on.first, let last = on.last else { return false }
        if !new { return true }
        var means = [Double]()
        for y in first...last {
            var s = 0
            for x in 0..<rgb.width { s += rgb.mn(x, y) }
            means.append(Double(s) / Double(rgb.width))
        }
        return means.min()! < means.max()! - 40
    }

    static var reelInfo = ""                 // how the last reel went, for the failed-catch log line

    /// Click while the bar colour is thin or gone, until the catch bar goes. The click count, nil if no bar came.
    static func reel(_ halt: () -> Bool) -> Int? {
        reelInfo = " bar_unread=true"
        guard let barBox = fbox("fishingMinigameBarOuter"), var park = fcentre("fishingMinigameFishButton") else { return 0 }
        Input.glide(park.0, park.1)
        var end = mono() + BAR_SHOWS_S
        var up = catchBarUp(new: true)
        while up != true && mono() < end && !halt() {
            rest(0.02)
            up = catchBarUp(new: true)
        }
        if up != true && ["line", "fish"].contains(waitState({ $0 != nil }, 1.0, halt) ?? "") {
            return nil                                       // no catch bar: a click here hits Exit
        }
        var bar = barRows(barBox)
        var colour = sample(bar, halt)
        bar = barRows(bar)
        let thin = max(3, pyRound(THIN * Double(bar.w)))
        let start = mono()
        var clicks = 0, seen = false, gone = 0, held = 0
        defer {
            let c = colour.map { "(\($0.0),\($0.1),\($0.2))" } ?? "None"
            reelInfo = String(format: " reel_s=%.1f colour=", mono() - start) + c + " no_click_looks=\(held)"
        }
        func hit() {
            if Game.rollWaiting {                    // a rolled aura waits: reel well above its buttons (a click counts anywhere)
                let c = Game.clientBox(0, 0, 1, 1)
                park = (c.cx, c.t + Int(0.3 * Double(c.h)))
            }
            let at = Input.cursor()
            if abs(at.0 - park.0) + abs(at.1 - park.1) > 30 { Input.moveTo(park.0, park.1, settle: 0) }
            fastClick()
            clicks += 1
        }
        var missing: Double?
        var plain = false                            // a look took the zone without the fill under it
        end = start + REEL_S
        while mono() < end && !halt() {
            let now = catchBarUp()
            seen = seen || now == true
            gone = seen && now == false ? gone + 1 : 0
            if gone >= GONE_LOOKS && mono() - start >= REEL_MIN_S { break }     // done, don't click the catch window
            guard let c = colour, !badColour(c) else {
                hit()                                // no real bar colour: click slow and safe
                rest(0.15)
                continue
            }
            let img = Screen.grab(bar)
            let span = runSpan(img, c)
            let width = span?.0
            missing = width != nil ? nil : (missing ?? mono())
            if let m = missing, mono() - m >= LOST_S {
                hit()                                // lost it for a while: slow and safe
                rest(0.15)
                continue
            }
            // a stray few px are clicked anyway; otherwise see what's left of the zone
            let side = width == nil || width! < thin ? nil : leftOf(img, span!.1)
            if side == "empty" {
                plain = true
            } else if side == "fill" && plain {
                let f = leftColour(img, span!.1)
                if !badColour(f) {
                    colour = f                       // the fill is in the zone now: track its colour
                    plain = false
                }
            }
            if width == nil || width! < thin || side == "empty" { hit() } else { held += 1 }
            rest(0.01)
        }
        return clicks
    }

    /// Shut the catch window once its X shows. "caught", "lost", "failed" or nil if stopped.
    static func closeCatch(_ halt: () -> Bool) -> String? {
        if !nap(CLOSE_WAIT_S, halt) { return nil }
        let x = Points.centre("fishingMinigameResultCloseButton")
        if let x = x { Input.glide(x.0, x.1) }               // hover the X, click as it shows
        let start = mono()
        var st: String?
        while !halt() {
            st = windowState()                       // only 'catch' once the X is drawn
            let waited = mono() - start
            if st == "catch" || st == "failed" || waited > SEE_CATCH_S * Game.LIMIT { break }
            if st == nil && waited > X_SHOWS_S * Game.LIMIT { break }     // can't read it here, assume the X is up
            rest(0.05)
        }
        if halt() { return nil }
        let up = st == "catch" || st == "failed" || xUp()    // a pale title over a blue or red world reads as Fish or Exit
        if (st == "fish" || st == "line") && !up { return "lost" }
        let seen = x != nil && up
        if seen, let x = x, !Input.click(x.0, x.1, park: false, settle: 0.05, travel: 0) { return nil }
        if st == "failed" {
            return (seen || fclick("fishingMinigameResultCloseButton", 0.1)) && !halt() ? "failed" : nil
        }
        if seen { return halt() ? nil : "caught" }           // still up: the next cast shuts it
        for go in 1...TRIES {
            if !fclick("fishingMinigameResultCloseButton", 0.1) { return nil }
            if waitState({ $0 != "catch" }, SEE_SHUT_S, halt) != "catch" { return halt() ? nil : "caught" }
            say("WARN catch_window_still_up attempt=\(go)/\(TRIES)")
        }
        return halt() ? nil : "caught"
    }

    /// Wait for Flarg's choices to show, pressing E once more if not. False if he never answers.
    static func talked(_ halt: () -> Bool) -> Bool {
        for go in 0..<2 {
            if go > 0 { press("e") }
            for _ in 0..<2 {
                if halt() { return false }
                Points.click("dialogueSkipDialogue", 0.05)
            }
            let end = mono() + TALK_WAIT_S * Game.LIMIT
            while mono() < end {
                if halt() { return false }
                if Points.choice("green") != nil || Points.choice("red") != nil { return true }
                rest(0.1)
            }
        }
        return false
    }

    // MARK: selling and buying at Captain Flarg (smart selling: by the "Sells for" price)

    /// N from "Sells for N" (0 with nothing picked), or nil unread. Only the number counts: the words follow the
    /// game's language.
    static func sellsFor() -> Int? {
        guard let last = Re.findall("\\d[\\d,.]*", shopText(SELLS_FOR)).last else { return nil }
        return Int(Re.sub("\\D", "", last))
    }

    /// The shop at full brightness: dimmed, it takes no clicks. Dimmed digits stay under 175.
    static func shopLit() -> Bool {
        guard let img = Points.grab(FISH_POINTS), !img.isEmpty else { return false }
        var n = 0
        for i in 0..<img.count where max(img.px[i * 3], img.px[i * 3 + 1], img.px[i * 3 + 2]) >= 180 { n += 1 }
        return Double(n) / Double(img.count) >= 0.01
    }

    static func sellClick(_ name: String, _ go: Int = 0) -> Bool {
        go > 0 ? Points.click(name, 0.1) : Points.click(name, 0, hover: SELL_HOVER_S * Game.LIMIT, travel: SELL_TRAVEL_S)
    }

    /// Click the first slot: true if the slot shows a fish, false if empty, nil on Stop or a failed click.
    /// Empty is re-read for 3 tries or SHOW_S, as a click can be lost.
    static func toSell(_ halt: () -> Bool) -> Bool? {
        let end = mono() + SHOW_S * Game.LIMIT
        var go = 0
        while go < 3 || mono() < end {
            catchShut()
            if halt() || !sellClick("fishingShopSellItem[1,1]", go) { return nil }
            if slotHasFish() { return true }                 // by sight, no reading: an empty slot is flat
            go += 1
            if !nap(0.2, halt) { return nil }
        }
        return false
    }

    static var looked: (Double, Double)?     // Sell Confirm's last look: green and other bright shares, for the log

    /// Sell Confirm's green Sell button on screen: enough green, little else bright (its label: up to 0.044 seen).
    static func confirmShown() -> Bool {
        looked = nil
        guard let img = Points.grab(SELL_YES), !img.isEmpty else { return false }
        var green = 0, other = 0
        for i in 0..<img.count {
            let r = Int(img.px[i * 3]), g = Int(img.px[i * 3 + 1]), b = Int(img.px[i * 3 + 2])
            if g >= 140 && g > r + 50 && g > b + 50 { green += 1 } else if max(r, g, b) >= 140 { other += 1 }
        }
        let n = Double(img.count)
        let o = Double(other) / n
        looked = (Double(green) / n, o)
        if Double(green) / n < 0.015 { return false }        // some windows draw it at 0.019
        return o < 0.06 || (o < 0.25 && resultState() != nil)       // a catch window's frame over it
    }

    /// A catch window left up sits over the shop and Sell Confirm, Sell included: shut it. True if one was up.
    @discardableResult
    static func catchShut() -> Bool {
        if resultState() == nil { return false }
        say("WARN catch_window_over_shop then=close")
        Points.click("fishingMinigameResultCloseButton", 0.3)
        return true
    }

    static func confirmUp() -> Bool {
        catchShut()
        return confirmShown()
    }

    /// Sell Confirm's X (top right) and Cancel, placed from its Sell button: the window scales as one.
    static func confirmSpots() -> [(Int, Int)] {
        guard let b = Points.box(SELL_YES) else { return [] }
        let bw = Double(b.w)
        let w = bw / 0.47 / 0.95, h = w / 2.423
        let top = Double(b.t) - 0.7 * h
        return [(pyRound(Double(b.l) + 0.895 * w + 0.075 * h), pyRound(top + 0.075 * h)),
                (pyRound(Double(b.l + b.r) / 2 + 0.53 / 0.47 * bw), pyRound(Double(b.t + b.b) / 2))]
    }

    /// Shut Sell Confirm without selling: X, then Cancel. True once gone, nil on Stop.
    static func confirmOff(_ halt: () -> Bool) -> Bool? {
        for (x, y) in confirmSpots() {
            catchShut()
            if halt() || !Input.click(x, y, park: false) { return nil }
            Game.paced(0.1)
            guard let gone = until({ !confirmUp() }, SELL_CLOSE_S, halt) else { return nil }
            if gone { return true }
        }
        return !confirmUp()
    }

    /// Press Sell till Sell Confirm shuts, 3 presses at most. true once shut, nil if still up, false on Stop or a
    /// failed click.
    static func answer(_ halt: () -> Bool, _ tell: (String) -> Void) -> Bool? {
        for go in 0..<3 {
            if go > 0 { tell("WARN sell_confirm_again") }
            catchShut()
            if halt() || !sellClick(SELL_YES, go) { return false }
            guard let shut = until({ !confirmUp() }, SELL_CLOSE_S, halt, SELL_LOOK_S) else { return false }
            if shut {
                _ = until(shopLit, SELL_DONE_S, halt, SELL_LOOK_S)
                _ = nap(0.05, halt)              // it looks bright just before it takes clicks
                return true
            }
        }
        return nil
    }

    /// true once sold, nil when it can't be (stop selling), false on Stop or a failed click.
    static func sellAll(_ halt: () -> Bool, _ tell: (String) -> Void = { say($0) }) -> Bool? {
        var stuck = 0
        for (go, wait) in CONFIRM_S.enumerated() {     // no Sell Confirm, or it won't take Sell: retry from the fish
            for name in (go > 0 ? ["fishingShopSellItem[1,1]"] : []) + ["fishingShopSellAllButton"] {
                catchShut()
                if halt() || !sellClick(name, go) { return false }
            }
            guard let seen = until(confirmUp, wait, halt, SELL_LOOK_S) else { return false }
            if !seen {
                tell("sell_click_missed try=\(go + 1)")
                continue
            }
            if let sold = answer(halt, tell) { return sold }
            stuck += 1
            let last = stuck > 1 || go == CONFIRM_S.count - 1
            tell("WARN sell_confirm_stuck presses=3 then=close next=\(last ? "stop_selling" : "sell_again")")
            if confirmOff(halt) == nil { return false }
            if last { return nil }
        }
        let share = { (v: Double?) in v.map { String(format: "%.3f", $0) } ?? "-" }
        tell("WARN sell_confirm_missing tries=3 green=\(share(looked?.0)) other=\(share(looked?.1)) next=stop_selling")
        return nil
    }

    /// Sell Confirm off, Close till the shop is gone, then Flarg's dialogue. False if the shop stays up.
    static func leaveShop(_ halt: () -> Bool, _ tell: (String) -> Void) -> Bool {
        var gone = false
        for go in 0..<3 {                        // a lost Close click leaves the shop up over Fish
            if go == 1 || confirmUp() {          // an unseen Sell Confirm blocks Close too
                if confirmOff(halt) == nil { return false }
            }
            if halt() || !Points.click("fishingShopCloseButton", 0.2) || !nap(0.4, halt) { return false }
            gone = until({ !shopOpen() }, 1.0, halt) == true
            if gone { break }
            tell("WARN shop_close_again")
        }
        Points.leaveDialogue(skip: true)         // his dialogue outlives the shop
        return gone
    }

    /// Sells the fish at Captain Flarg, a Sell All per kind till the bag is empty (Sell all off: `times` at most).
    /// The Sell Alls done, or nil. A step stuck for SELL_STALL_S leaves the shop and fishing goes on.
    static func sell(_ halt: () -> Bool, _ times: Int = 1, _ tell: (String) -> Void = { say($0) }, every: Bool = true,
                     alive: () -> Void = {}) -> Int? {
        var end = 0.0
        func fresh() { end = mono() + SELL_STALL_S * Game.LIMIT }
        fresh()
        func stop() -> Bool { halt() || mono() > end }
        var step = "sell_choice", done = 0
        var seen = [Double?]()
        func visit() -> Bool {
            if !Points.click("dialogueChoice[1 of 1]", 0.4) { return false }     // middle choice is Sell Fish
            if Points.leaveDialogue() && !nap(0.3, stop) { return false }        // his dialogue covers the shop
            step = "shop_open"
            guard let up = until(shopOpen, 3.0, stop) else { return false }      // drawn yet? by colour
            if popup() {                         // a Confirm Purchase left up covers the shop
                tell("WARN left_open_closed what=\"Confirm Purchase\"")
                _ = tapShop(POPUP_X, 0.3)
            }
            let before = steadyPoints(stop)
            seen.append(before)
            step = "sell_tab"
            if stop() || !Points.click("fishingShopSellTab", 0.1) { return false }
            for go in 0..<2 {                    // Sell Alls but no points: once more
                var n = 0
                while n < (every ? SELL_MAX : max(1, times)) {
                    step = "pick_fish"
                    guard let left = toSell(stop) else { return false }
                    if !left {
                        if done == 0 { tell("sell_bag_empty shop_seen=\(up) points=\(before.map { "\(Int($0))" } ?? "None")") }
                        break
                    }
                    fresh()
                    step = "sell_all"
                    guard let sold = sellAll(stop, tell) else { break }
                    if !sold { return false }
                    n += 1
                    done += 1
                    fresh()
                    alive()
                }
                if n == 0 { break }
                let after = steadyPoints(stop)
                sawPoints(after)
                let show = { (v: Double?) in v.map { "\(Int($0))" } ?? "None" }
                tell("sell_points before=\(show(before)) after=\(show(after)) sell_alls=\(n)")
                // a big total shows rounded (12.3k), so a small sale can read +0; costs one empty look
                guard let b = before, let a = after, a <= b else { break }
                tell("WARN sell_no_points sell_alls=\(n) next=\(go > 0 ? "carry_on" : "sell_again")")
            }
            return true
        }
        let ok = visit()
        if halt() { return nil }
        if !ok { tell("WARN sell_step_failed step=\(step) why=\(stop() ? "timeout" : "no_click") then=leave_shop") }
        if !leaveShop(halt, tell) && halt() { return nil }
        return ok || done > 0 ? done : nil
    }
}

extension Fishing {
    // the Buy tab's items, and what buying from it remembers
    static let SHOP_ITEMS = ["Lucky Potion", "Speed Potion", "Wind essence", "Icicle", "Rainy Bottle", "Haste Potion III",
                             "Fortune Potion III",
                             "Gladiator Potion", "Eternal Flame", "Curruptaine", "Hour Glass", "NULL?",
                             "Potion of Bound", "Warp Potion", "Heavenly Potion"]
    static let MAX_BUY = 1000
    static let MOST_WANTED = 1_000_000
    static let DAILY: [String: Int] = ["Potion of Bound": 2, "Warp Potion": 1, "Heavenly Potion": 1]    // a day's stock
    static let SCROLLS = 4
    static let NO_POINTS_S = 1800.0
    static let RETRY_S = 600.0
    static let STEADY_S = 4.0
    static var PRICES_FILE: String { Paths.inApp("shop_prices.json") }
    /// Why the last buy ended ("bought", "sold_out", "no_points") and the restock wait read on the shop.
    @Locked static var lastBuy: (why: String?, restock: Int?) = (nil, nil)
    @Locked static var knownPoints: Double? = nil
    @Locked static var prices: [String: Double] = {
        guard let d = FileManager.default.contents(atPath: Paths.inApp("shop_prices.json")),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }()

    private static func tapShop(_ name: String, _ settle: Double = 0.3) -> Bool { Points.click(name, settle) }

    /// The shop area a name stands for; "sellsFor" is the strip between the picked fish's name and Sell All.
    private static func shopBox(_ area: String) -> IBox? {
        if area != SELLS_FOR { return Points.box(area) }
        guard let a = Points.box(PRODUCT_NAME), let b = Points.box("fishingShopSellAllButton") else { return nil }
        return IBox(a.l, a.b, b.r, b.t)
    }

    /// The number in a price or the fish points ("5,500", "12.3k"), or nil. "5.500" is a comma read as a dot.
    /// One without its commas ("5500") only counts when `loose`.
    static func number(_ text: String, loose: Bool = false) -> Double? {
        guard let m = Re.search("(\\d[\\d,.]*)([kmb]?)", text), var digits = m[1] else { return nil }
        let unit = m[2] ?? ""
        if unit.isEmpty { digits = Re.sub("\\.(?=\\d{3}(?!\\d))", ",", digits) }
        if Re.fullmatch("\\d{1,3}(,\\d{3})*|\\d{1,3}\\.\\d+", digits) == nil && !(loose && digits.isDecimalNumber) { return nil }
        return Double(digits.replacingOccurrences(of: ",", with: "")).map { $0 * (["": 1, "k": 1e3, "m": 1e6, "b": 1e9][unit] ?? 1) }
    }

    /// OCR of part of the shop as (squashed text, x, y) on screen.
    private static func shopLines(_ area: String, fast: Bool = false) -> [(String, Double, Double)] {
        guard let b = shopBox(area), b.w > 0, b.h > 0 else { return [] }
        // text touching the edge reads in pieces: 8 px of the edge's own colour around it
        return OCR.read(Screen.grab(b).padded(8), fast: fast).map {
            (Re.sub("[^a-z0-9/.,]", "", $0.text.lowercased()), Double(b.l - 8) + Double($0.box.midX), Double(b.t - 8) + Double($0.box.midY))
        }
    }

    static func shopText(_ area: String, fast: Bool = false) -> String { shopLines(area, fast: fast).map { $0.0 }.joined() }

    private static func like(_ seen: String, _ want: String) -> Bool {
        seen.contains(want) || SequenceMatcher(seen, want).ratio() >= 0.8
    }

    /// Is the shop up? Its points bar is cyan text on dark: told by colour, no reading.
    static func shopOpen() -> Bool {
        guard let img = Points.grab(FISH_POINTS), !img.isEmpty else { return false }
        var cyan = 0, dark = 0
        for i in 0..<img.count {
            let r = Int(img.px[i * 3]), g = Int(img.px[i * 3 + 1]), b = Int(img.px[i * 3 + 2])
            if b - r > 60 && g - r > 40 && b > 110 { cyan += 1 }
            if max(r, g, b) < 60 { dark += 1 }
        }
        let n = Double(img.count)
        return Double(cyan) / n >= 0.03 && Double(dark) / n >= 0.6
    }

    /// The Sell page's first slot holds a fish (33 and up). An empty bag draws no slot there: up to 14, an aura behind.
    static func slotHasFish() -> Bool {
        guard let img = Points.grab("fishingShopSellItem[1,1]"), !img.isEmpty else { return false }
        var sum = 0.0, sq = 0.0
        for v in img.px { let d = Double(v); sum += d; sq += d * d }
        let n = Double(img.px.count), m = sum / n
        return (sq / n - m * m).squareRoot() > 20
    }

    /// Fish points from the shop's top bar (or a price), or nil. Skips a number caught while it counts up.
    static func shopPoints(_ area: String = FISH_POINTS, fast: Bool = false) -> Double? { number(shopText(area, fast: fast)) }

    /// Fish points read the same twice in a row once they stop counting up, or nil.
    static func steadyPoints(_ halt: () -> Bool) -> Double? {
        var last: Double?
        let end = mono() + STEADY_S * Game.LIMIT
        while mono() < end {
            let p = shopPoints()
            if let p = p, p == last { return p }
            last = p
            if !nap(0.25, halt) { return nil }
        }
        return nil
    }

    static func until(_ seen: () -> Bool, _ seconds: Double, _ halt: () -> Bool, _ gap: Double = 0.2) -> Bool? {
        let end = mono() + seconds * Game.LIMIT
        while mono() < end {
            if seen() { return true }
            if !nap(gap, halt) { return nil }
        }
        return seen()
    }

    /// The Buy grid read, prices under each name learned on the way (kept in shop_prices.json).
    private static func grid() -> [(String, Double, Double)] {
        let g = shopLines(BUY_GRID)
        learnPrices(g)
        return g
    }

    private static func learnPrices(_ grid: [(String, Double, Double)]) {
        guard let b = Points.box(SLOT) else { return }
        let w = Double(b.w), h = Double(b.h)
        var new = [String: Double]()
        for (name, x, y) in grid where Re.search("[a-z]{3}", name) != nil && !name.contains("soldout") {
            for (text, px, py) in grid {
                if Re.fullmatch("\\d[\\d,.]*[kmb]?", text) == nil || !(0.15 * h < py - y && py - y < 0.4 * h) || abs(px - x) >= 0.6 * w { continue }
                if let price = number(text, loose: true), price > 0 { new[name] = price }
                break
            }
        }
        let had = prices
        if new.isEmpty || !new.contains(where: { had[$0.key] != $0.value }) { return }
        let all = had.merging(new) { $1 }
        prices = all
        Paths.ensureAppDir()
        if let data = try? JSONSerialization.data(withJSONObject: all) { FileManager.default.createFile(atPath: PRICES_FILE, contents: data) }
    }

    static func sawPoints(_ v: Double?) { if let v = v { knownPoints = v } }

    /// Can the last points read pay for `amount` of `item`? nil if its price or the points aren't known yet.
    static func affords(_ item: String, _ amount: Int? = 1) -> Bool? {
        guard let unit = prices[Re.sub("[^a-z0-9]", "", item.lowercased())], let have = knownPoints else { return nil }
        return have >= unit * Double(max(1, amount ?? 1))
    }

    /// The restock countdown left of the points bar, in seconds, or nil.
    static func restockLeft() -> Int? {
        guard let b = Points.box(FISH_POINTS) else { return nil }
        let w = Double(b.w)
        let img = Screen.grab(IBox(pyRound(Double(b.l) - 2.6 * w), b.t, pyRound(Double(b.l) - 1.1 * w), b.b))
        let t = Re.sub("[^0-9hms]", "", OCR.lines(img).joined().lowercased().replacingOccurrences(of: "o", with: "0"))
        guard !t.isEmpty, let m = Re.search("(?:(\\d+)h)?(?:(\\d+)m)?(?:(\\d+)s)?$", t), m[1] != nil || m[2] != nil || m[3] != nil else { return nil }
        return (Int(m[1] ?? "") ?? 0) * 3600 + (Int(m[2] ?? "") ?? 0) * 60 + (Int(m[3] ?? "") ?? 0)
    }

    /// Scroll the Buy grid `notches` (positive = down).
    private static func wheel(_ notches: Int) -> Bool {
        guard let at = Points.centre(BUY_GRID) else { return false }
        Input.glide(at.0, at.1)
        Input.moveTo(at.0 + 3, at.1 + 3)
        rest(0.3)
        for _ in 0..<abs(notches) {
            Input.scroll(notches > 0 ? 1 : -1)
            Game.paced(0.08)
        }
        rest(0.4)
        return true
    }

    /// Is the Confirm Purchase window up? (Its title often reads "Confirm Purchose".)
    private static func popup() -> Bool { shopText(HEADER).contains("confirm") }

    /// (typed amount, most there is) off the Confirm window: "250 / 1,000".
    private static func amountShown() -> (Int, Int?) {
        let lines = shopLines(AMOUNT_TEXT).map { $0.0 }
        for t in lines.filter({ $0.contains("/") }).isEmpty ? [lines.joined()] : lines.filter({ $0.contains("/") }) {
            if let m = Re.search("^(\\d[\\d,]*)/(\\d[\\d,]*)?", t) {
                return (Int((m[1] ?? "0").replacingOccurrences(of: ",", with: "")) ?? 0,
                        m[2].flatMap { Int($0.replacingOccurrences(of: ",", with: "")) })
            }
        }
        return (0, nil)
    }

    @discardableResult
    private static func shutShop(_ halt: () -> Bool, popup up: Bool = false) -> Bool {
        if up || popup() { _ = tapShop(POPUP_X, 0.3) }
        let closed = Points.click("fishingShopCloseButton", 0.2)
        if nap(0.4, halt) { Points.leaveDialogue(skip: true) }
        return closed
    }

    /// Buy's answer when Confirm was pressed but the fish points didn't go down: maybe not bought.
    static let UNCONFIRMED = -1

    /// Buy `amount` of `item` (nil: all there are, as many as the points pay for) at Flarg, his choices showing:
    /// how many, 0 if sold out or unaffordable, UNCONFIRMED if the points didn't go down, or nil if it went wrong.
    /// lastBuy says why and when the shop restocks.
    static func buy(_ halt: () -> Bool, item: String = "Lucky Potion", amount amountIn: Int? = 250,
                    _ tell: (String) -> Void = { say($0) }) -> Int? {
        let want = Re.sub("[^a-z0-9]", "", item.lowercased())
        lastBuy = (nil, nil)
        if !Points.click("dialogueChoice[1 of 1]", 0.4) { return nil }
        if Points.leaveDialogue() && !nap(0.3, halt) { return nil }
        if until(shopOpen, 3.0, halt) == nil { return nil }       // shop drawn, or the Buy click is lost
        lastBuy.restock = restockLeft()
        var g = [(String, Double, Double)]()
        var found: (String, Double, Double)?
        for go in 0..<3 {                                   // retry a Buy click that came too early
            if halt() || !tapShop(BUY_TAB, 0.5) { return nil }
            if popup() { _ = tapShop(POPUP_X, 0.3) }        // left up earlier, covers the grid
            g = grid()
            found = g.first { like($0.0, want) }
            if !g.isEmpty && found == nil {                 // not in view: from the top, then down a bit at a time
                for step in [-4 * SCROLLS] + Array(repeating: 3, count: SCROLLS) {
                    if halt() || !wheel(step) { return nil }
                    g = grid()
                    found = g.first { like($0.0, want) }
                    if found != nil { break }
                }
            }
            if found != nil { break }
            tell("buy_tab_retry go=\(go + 1)")
        }
        guard let hit = found else {
            tell("WARN buy_item_missing item=\"\(item)\" read=[\(g.map { $0.0 }.joined(separator: ","))]")
            shutShop(halt)
            return nil
        }
        let (_, x, y) = hit
        let slot = Points.box(SLOT)
        let w = Double(slot?.w ?? 0), h = Double(slot?.h ?? 0)
        if g.contains(where: { $0.0.contains("soldout") && abs($0.1 - x) < w / 2 && -h / 2 < $0.2 - y && $0.2 - y < h / 4 }) {
            tell("buy_sold_out item=\"\(item)\" at=grid")
            lastBuy.why = "sold_out"
            return shutShop(halt) ? 0 : nil
        }
        if halt() || !Input.click(Int(x), Int(y), park: false) { return nil }
        Game.paced(0.4)
        if !like(shopText(PRODUCT_NAME), want) {
            tell("WARN buy_pick_failed item=\"\(item)\"")
            shutShop(halt)
            return nil
        }
        var opened = false
        for _ in 0..<2 {                                    // retry a lost click
            if halt() || !tapShop(PURCHASE, 0.5) { return nil }
            guard let o = until(popup, 1.5, halt) else { return nil }
            if o { opened = true; break }
        }
        if !opened {
            tell("WARN buy_no_confirm item=\"\(item)\" maybe=sold_out")
            lastBuy.why = "sold_out"
            return shutShop(halt) ? 0 : nil
        }
        if shopText(AMOUNT_TEXT).contains("soldout") {
            tell("buy_sold_out item=\"\(item)\" at=confirm")
            lastBuy.why = "sold_out"
            return shutShop(halt, popup: true) ? 0 : nil
        }
        var (shown, most) = amountShown()                   // "1 / 1,000": the box starts at 1
        var unit = shown == 1 ? shopPoints(PRICE) : nil     // so the price is for one
        let sure = unit.map { $0 > 0 && $0.truncatingRemainder(dividingBy: 1) == 0 } ?? false     // "4.50": prices are whole, so a misread
        let known = prices
        let shelf = g.first { like($0.0, want) && known[$0.0] != nil }.flatMap { known[$0.0] } ?? known[want]
        if let s = shelf, s > 0, !sure || String(Int(unit ?? 0)) == "6\(Int(s))" { unit = s }   // unread, or the sign before it read as a 6
        let before = steadyPoints(halt)
        sawPoints(before)
        let have = before ?? knownPoints
        if let u = unit { prices[want] = u }
        var amount = amountIn ?? min(most ?? 1, MAX_BUY)    // nil = all: the stock, as many as the points pay for
        if amountIn == nil, let u = unit, u > 0, let b = have { amount = min(amount, Int(b / u)) }
        if let mo = most, amount > mo {
            tell("WARN buy_amount_capped allowed=\(mo) want=\(amount)")
            amount = mo
        }
        let n = amount
        let need = unit.map { $0 * Double(n) } ?? Double(n)    // every item costs 1+ points each
        let least = sure ? need : Double(n)                 // a shelf price can be too high: a paid buy still counts
        if n < 1 || (have.map { need > $0 } ?? false) {
            tell("WARN buy_no_points n=\(n) item=\"\(item)\" cost=\(Int(need)) points=\(Int(have ?? 0))")
            lastBuy.why = "no_points"
            return shutShop(halt, popup: true) ? 0 : nil    // pressing it now leaves the button dead
        }
        if n != 1 {                                         // only another amount is typed; then the price buys
            for _ in 0..<2 {                                // retry a lost click or key
                if halt() || !tapShop(AMOUNT_BOX, 0.2) { return nil }
                Input.typeTerm(String(n))
                press("enter")                              // the game takes the amount on Enter
                _ = nap(0.3, halt)
                shown = amountShown().0
                if let mo = most, shown > mo { shown /= 10 }      // "2501/1,000": the last digit is the misread /
                if shown != n, let typed = Int(Re.sub("[^0-9]", "", shopText(AMOUNT_BOX))) { shown = typed }   // the line lags
                if shown == n { break }
            }
            if shown != n {                                 // never a buy of the wrong amount
                tell("WARN buy_amount_wrong shown=\(shown) want=\(n)")
                shutShop(halt, popup: true)
                return nil
            }
        }
        _ = most
        if halt() || !tapShop(CONFIRM, 0.3) { return nil }
        let stop = { Game.ABORT }                           // pressed: wait for the answer, or the buy repeats
        // half the price: the points bar rounds big numbers (12.3k)
        let paid = { () -> Bool in
            guard let b = before else { return false }
            return b - (shopPoints() ?? b) >= least / 2
        }
        if until({ paid() || !popup() }, BUY_WAIT_S, stop) == nil { return nil }
        let doneRead: Bool? = before != nil ? until(paid, 1.5, stop) : !popup()      // points redraw a bit after
        guard var ok = doneRead, !stop() else { return nil }
        let after = ok ? shopPoints() : steadyPoints(stop)
        let showP = { (v: Double?) in v.map { "\(Int($0))" } ?? "?" }
        if !ok, let b = before, after == nil || after! > b + least / 2 {    // points can't go up: a misread
            tell("WARN buy_points_unsure item=\"\(item)\" points_before=\(Int(b)) points_after=\(showP(after))")
            ok = true
        }
        if !ok {                                            // the points didn't go down: not bought
            tell("WARN buy_unconfirmed item=\"\(item)\" points_before=\(showP(before)) points_after=\(showP(after))")
            shutShop(halt)
            return UNCONFIRMED
        }
        lastBuy.why = "bought"
        let left = have.map { $0 - need }
        if let b = before {
            sawPoints(after.map { $0 <= b } == true ? after : left)
        } else {                                            // the bar may still show the old points
            sawPoints([after, left].compactMap { $0 }.min())
        }
        tell("bought n=\(n) item=\"\(item)\" points_before=\(showP(before)) points_after=\(showP(after))")
        shutShop(halt)
        return n
    }

    /// {item: amount (nil = all)} from the auto-buy settings; a day's stock for the daily items.
    static func shopWanted(_ cfg: [String: Any]) -> [String: Int?] {
        guard cfg.bool("fish_shop_on"), let items = cfg["fish_shop"] as? [String: Any] else { return [:] }
        var out = [String: Int?]()
        for (n, q) in items {
            if let d = DAILY[n] { out[n] = d; continue }
            let v = (q as? NSNumber)?.intValue ?? Int((q as? String) ?? "")
            out[n] = v.map { $0 > 0 ? min($0, MOST_WANTED) : nil } ?? nil
        }
        return out
    }
}

/// One fishing session: get to the spot, catch, and step through a failsafe when nothing bites.
final class Fisher {
    var shopRoute: Fishing.Route
    var spotRoute: Fishing.Route
    let sellEvery: Int
    let sellAmount: Int
    let sellAll: Bool
    let fullCheck: Bool
    let say: (String) -> Void
    let report: ((String) -> Void)?          // failsafe steps go to the webhook
    var slowDown: ((() -> Bool) -> Void)?    // your kept Abyssal Hunter comes off: the walks are timed without it
    private var builtInWalk = true           // the walks are ours, not an import's
    var atSpot = false
    var castAt = mono()
    var idle = 0
    var stage = 0
    var caught = 0, sinceSell = 0
    var lostRun = 0
    var zoomed = false
    var hold = false                         // merchant: land the fish, then stop casting
    var pause = false                        // SC/BR: land the fish, then wait uncast
    var lineOut = false
    var recast = false                       // something else used the screen, cast again before waiting
    var dry = 0
    var afterSell = false                    // next cast is the first since selling
    var rejoin: String?                      // for the app: rejoin Roblox
    var toBuy: (String, Int)?                // buy this at Flarg on the next walk
    var bought: Int??                        // the last buy: how many, .some(nil) if it went wrong, nil if none yet
    var cut: () -> String = { "" }           // why to stop the walk to Flarg ("" = keep walking)
    private var unbarred: Double?            // cast already logged as lit with no bar
    private var nudged = false               // stepped forward once this walk for a missing fish menu
    private var lostWalks = 0                // walks that missed the spot in a row (wrong VIP setting?)
    var alive: () -> Void = {}               // a long sale is still moving (for the stall watchdog)
    var shopList: () -> [String: Int?] = { [:] }    // Flarg auto-buy: item -> amount (nil = all)
    private var shopNext = [String: Double]()        // item -> when it's due again
    private var shopTripAt = -Fishing.RETRY_S
    var joined: () -> Double = { 0 }                 // the app sets it: mono() of the last server join
    private var noCast = false               // shop leg of a reset-and-walk-again route: cast after the fish walk
    private var full = false                 // bag reported full: a fish-only import can't sell it
    private var walkedAt = 0.0               // mono() of the last walk to the spot
    private var atSpawn = false              // no walk since the last join: the character is still at spawn

    init(vip: Bool = true, sellEvery: Int = 0, sellAmount: Int = 10, sellAll: Bool = true, fullCheck: Bool = true,
         say: @escaping (String) -> Void = { Log.out($0) }, report: ((String) -> Void)? = nil) {
        if vip {
            shopRoute = Fishing.TO_SHOP
            spotRoute = Fishing.TO_SPOT
        } else {
            shopRoute = Fishing.TO_SHOP_FREE
            spotRoute = Fishing.TO_SPOT_FREE
        }
        self.sellEvery = max(0, sellEvery)
        self.sellAmount = max(1, sellAmount)
        self.sellAll = sellAll
        self.fullCheck = fullCheck
        Fishing.bugged = false
        self.say = say
        self.report = report
    }

    @discardableResult
    func cast(_ halt: () -> Bool, zoom: Double? = nil) -> Bool {
        if noCast { return !halt() }
        recast = false                           // a second cast would hit Exit and cancel this one
        let z = zoom ?? (zoomed ? Fishing.ZOOM_TOPUP_S : Fishing.ZOOM_OUT_S)
        let done = Fishing.cast(halt, z, fullCheck)
        if done == .full { return fullBag() }
        if done == .gone {                       // step() steps forward, then walks again
            say("WARN cast_no_fish_menu")
            lineOut = false
            castAt = mono()
            return !halt()
        }
        afterSell = false
        let ok = done == .done && Fishing.nap(0.5, halt)
        zoomed = zoomed || ok
        lineOut = ok
        if ok { lostWalks = 0 }
        castAt = mono()
        idle = Fishing.iconLevel()
        Fishing.peak = 0
        Fishing.dipped = false
        return ok
    }

    /// Sell, or rejoin if it's still full on the first cast after selling. why: not seen as full, just stuck.
    func fullBag(_ why: String? = nil) -> Bool {
        full = true
        lineOut = false
        atSpot = false
        if afterSell {
            rejoin = "\(why ?? "inventory still full") right after selling"
            failsafe("\(rejoin!): rejoining")
        } else {
            failsafe("\(why ?? "inventory full"): selling", send: why != nil)     // a full bag is the usual sell
        }
        sinceSell = 0
        return true
    }

    func failsafe(_ what: String, send: Bool = true) {
        say("WARN failsafe msg=\"\(what)\"")
        if send { report?(what.capitalisedFirst) }
        Fishing.catchShut()                                  // a catch window over the shop hides its buttons
        if Fishing.confirmShown() && Fishing.confirmOff({ Game.ABORT }) == true {     // and Sell Confirm blocks Close
            say("WARN left_open_closed what=\"Sell Confirm\"")
        }
        Points.click("fishingShopCloseButton", 0.2)          // a leftover Fishing Shop covers everything else
        let shuts: [(String, () -> Bool)] = [("Memory Match", MemoryMatch.shutBoard), ("Daily Rewards", Game.shutDaily),
                                             ("NPC dialogue", { Points.leaveDialogue(skip: true) }),
                                             ("NPC talk", { Points.skipTalk(self.say) })]
        for (name, shut) in shuts where shut() {
            say("WARN left_open_closed what=\"\(name)\"")     // these cover it too when left up
        }
    }

    /// We got moved (rejoin, merchant teleport): walk back before casting.
    func lost() {
        atSpot = false
        lineOut = false
        zoomed = false
        hold = false
    }

    /// Press Exit, only if it's showing (the same spot is Fish otherwise).
    func reelIn(_ halt: () -> Bool) -> Bool {
        if Fishing.windowState() == "line" { Fishing.fclick("fishingMinigameFishButton", 0.2) }
        lineOut = false
        return !halt()
    }

    /// To the spot, by the imported AHK walks (FishingPaths) when there are some, else the built-in ones.
    func toSpot(_ halt: () -> Bool, selling: Bool = true) -> Bool {
        var plan = FishingPaths.walks()
        let wasFull = full
        full = false
        atSpawn = joined() > walkedAt            // just joined: no reset before the fish walk
        walkedAt = mono()
        if var p = plan, p.fish == nil, p.sell != nil {   // sell path only: its walk back, else the built-in walk
            p.fish = p.back ?? spotRoute
            p.continuous = true
            plan = p
        }
        guard let p = plan, let kind = p.shape, let fish = p.fish else {
            if plan != nil { say("WARN imported_path no_fish_walk then=builtin_walks") }
            return walkToSpot(halt, selling: selling)
        }
        let shop: Fishing.Route, spot: Fishing.Route, then: Fishing.Route?
        if kind == "continuous", let sell = p.sell {
            (shop, spot, then) = (sell, fish, nil)
        } else if let sell = p.sell {
            shop = kind == "from_spot" ? FishingPaths.splice(fish, sell) : sell
            (spot, then) = p.back.map { ($0, nil) } ?? ([], fish)
        } else if toBuy != nil || !shopDue().isEmpty {   // nothing to sell on the import: the built-in walk to Flarg buys
            (shop, spot, then) = (shopRoute, [], fish)
        } else if wasFull {                      // full bag, no shop walk imported: the built-in walk sells it
            say("walk_to_spot path=builtin why=full_bag_fish_only_import")
            let ok = walkToSpot(halt, selling: selling)
            full = full || !ok                   // not sold yet: the next walk tries again
            return ok
        } else {
            say("walk_to_spot path=imported shape=fish_only flarg=none")
            Fishing.fclick("fishingMinigameResultCloseButton", 0.2)
            sinceSell = 0                        // nothing to sell; sellEvery still re-walks every N catches
            afterSell = false
            return walkCast(halt, fish)
        }
        say("walk_to_spot path=imported shape=\(kind) back=\(then == nil ? "walk" : "reset")")
        let builtin = (shopRoute, spotRoute)
        (shopRoute, spotRoute, noCast, builtInWalk) = (shop, spot, then != nil, false)
        let ok = walkToSpot(halt, selling: selling)
        ((shopRoute, spotRoute), noCast, builtInWalk) = (builtin, false, true)
        atSpawn = false                          // it walked (and sold): back to spawn before the fish walk
        return ok && (then.map { walkCast(halt, $0) } ?? true)
    }

    /// Reset at spawn (not when just joined: already there), walk `route` to the spot and cast.
    private func walkCast(_ halt: () -> Bool, _ route: Fishing.Route) -> Bool {
        atSpot = false
        zoomed = false                           // respawn resets the camera
        let fresh = atSpawn
        atSpawn = false
        if fresh { say("walk_to_spot reset=skipped why=just_joined") }
        if !(fresh || Fishing.respawn(halt)) || !Game.alignCamera(halt) {
            if Game.alignFails >= Fishing.ALIGN_REJOIN && !halt() {
                rejoin = "Collection would not open or shut \(Game.alignFails) times in a row"
                failsafe("\(rejoin!): rejoining")
            }
            return false
        }
        if Fishing.walk(route, halt, Fishing.onSpot) == .cut { return false }
        atSpot = true
        nudged = false
        if !cast(halt) {
            atSpot = false
            return false
        }
        return true
    }

    /// Spawn -> Flarg (buy what's asked for, then sell unless `selling` is false) -> fishing spot, then cast.
    private func walkToSpot(_ halt: () -> Bool, selling sellingIn: Bool = true) -> Bool {
        var selling = sellingIn
        let speed = !builtInWalk ? "own" : isVIPWalk ? "vip" : "normal"        // which walk timing, for reports
        say("walk_to_spot flarg=\(selling ? "sell" : "buy") speed=\(speed)")
        zoomed = false                           // zoom out again at the spot
        Fishing.fclick("fishingMinigameResultCloseButton", 0.2)   // a catch left for the next cast would cover the shop
        if builtInWalk { slowDown?(halt) }       // an imported path keeps the aura it was made with
        for trip in 1...Fishing.SHOP_TRIPS {
            if !Fishing.respawn(halt) || !Game.alignCamera(halt) {
                if Game.alignFails >= Fishing.ALIGN_REJOIN && !halt() {
                    rejoin = "Collection would not open or shut \(Game.alignFails) times in a row"
                    failsafe("\(rejoin!): rejoining")
                }
                return false
            }
            if !Fishing.walk(shopRoute, { halt() || !self.cut().isEmpty }) || !Fishing.nap(0.3, halt) {
                if !cut().isEmpty && !halt() { say("walk_cut why=\"\(cut())\"") }
                return false
            }
            if Fishing.talked(halt) || closer(halt) {
                var again = false                    // his choices are gone after a buy: talk again
                if toBuy != nil {
                    if !buyNow(halt) { return false }
                    again = true
                }
                for item in shopDue() {
                    if again && !talkAgain(halt, "buy") { break }
                    if !shopBuy(halt, item) { return false }
                    again = true
                }
                if selling && again && !talkAgain(halt, "sell") { selling = false }
                if selling {
                    if let sold = Fishing.sell(halt, sellAmount, say, every: sellAll, alive: alive) {      // 0 = bag was empty
                        say("sell_done sell_alls=\(sold) caught_since=\(sinceSell)")
                        sinceSell = 0
                    } else if halt() {
                        return false
                    } else {
                        say(sellEvery > 0 ? "WARN sell_failed retry_after=\(sellEvery)" : "WARN sell_failed")
                        sinceSell = 0
                    }
                }
                break
            }
            if halt() { return false }
            say("WARN flarg_no_dialogue attempt=\(trip)/\(Fishing.SHOP_TRIPS) next="
                + (trip < Fishing.SHOP_TRIPS ? "walk_again" : "fish_without_selling"))
            Points.skipTalk(say)                     // a talk left up eats E
            if trip == Fishing.SHOP_TRIPS && selling { sinceSell = 0 }     // so it retries after the next batch
        }
        if !Fishing.nap(0.2, halt) { return false }
        if spotRoute.isEmpty { afterSell = true; return !halt() }                // the fish walk comes next, from spawn
        let walked = Fishing.walk(spotRoute, halt, Fishing.onSpot)
        if walked == .cut { return false }
        if walked == .arrived { say("walk_stopped why=fish_menu") }
        atSpot = true
        afterSell = true
        nudged = false
        if !cast(halt) {
            atSpot = false
            return false
        }
        return true
    }

    private var isVIPWalk: Bool { spotRoute.last?.0 == Fishing.TO_SPOT.last?.0 }

    /// Flarg didn't answer: from a camera zoomed far out his prompt can stay away. Zoom in (not right into first
    /// person) and press E again.
    private func closer(_ halt: () -> Bool) -> Bool {
        if halt() || Roblox.takeForeground() == nil { return false }
        for (key, hold) in [("i", Fishing.ZOOM_OUT_S), ("o", Fishing.ZOOM_TOPUP_S)] {
            Input.keyDown(key)
            let ok = Fishing.nap(hold, halt)
            Input.keyUp(key)
            if !ok { return false }
        }
        Fishing.press("e")
        let ok = Fishing.nap(0.3, halt) && Fishing.talked(halt)
        say("flarg_zoomed_in answered=\(ok)")
        return ok
    }

    /// Talk to Flarg again (we're beside him) and buy. False only on Stop.
    func buyHere(_ halt: () -> Bool) -> Bool {
        Fishing.press("e")
        if !Fishing.nap(0.3, halt) || !Fishing.talked(halt) {
            say("WARN flarg_no_choices for=buy retry=next_trip")
            return !halt()
        }
        return buyNow(halt)
    }

    /// E again beside Flarg, for his choices. False if he didn't answer (or on Stop).
    func talkAgain(_ halt: () -> Bool, _ why: String) -> Bool {
        Fishing.press("e")
        if Fishing.nap(0.3, halt) && Fishing.talked(halt) { return true }
        if !halt() { say("WARN flarg_no_choices for=\(why) retry=next_trip") }
        return false
    }

    /// Auto-buy items due now (and not known to be unaffordable).
    func shopDue() -> [String] {
        let now = mono(), wants = shopList()
        return wants.keys.sorted().filter { (shopNext[$0] ?? 0) <= now && Fishing.affords($0, wants[$0] ?? nil) != false }
    }

    /// Something to buy is due: worth a trip of its own (at most every RETRY_S).
    func shopTrip() -> Bool {
        if shopDue().isEmpty || mono() - shopTripAt < Fishing.RETRY_S { return false }
        shopTripAt = mono()
        return true
    }

    /// Buy an auto-buy item, in batches of up to MAX_BUY, then wait till it restocks (or longer when short of points).
    func shopBuy(_ halt: () -> Bool, _ item: String) -> Bool {
        let want = shopList()[item] ?? nil
        var got: Int?, total = 0
        while true {
            let batch = want.map { min($0 - total, Fishing.MAX_BUY) }
            got = Fishing.buy(halt, item: item, amount: batch, say)
            if halt() { return false }
            guard let g = got, g >= 1 else { break }
            total += g
            if want == nil || total >= want! || !talkAgain(halt, "buy") { break }
        }
        if total > 0, let w = want, total < w { say("shop_auto_short item=\"\(item)\" bought=\(total) wanted=\(w)") }
        if total > 0 { got = total }
        let (why, left) = Fishing.lastBuy
        let wait = why == "bought" || why == "sold_out" ? (left.map { Double($0) + 60 } ?? 3600)
            : why == "no_points" || got == Fishing.UNCONFIRMED ? Fishing.NO_POINTS_S : Fishing.RETRY_S     // pressed, the shop said no
        shopNext[item] = mono() + wait
        say("shop_auto item=\"\(item)\" got=\(got.map { "\($0)" } ?? "False") why=\(why ?? "failed") next_s=\(Int(wait))")
        return true
    }

    /// The Fish button is back after a catch (a leftover catch window is shut on the way).
    func fishButton(_ halt: () -> Bool) -> Bool {
        var st = Fishing.waitState("fish", Fishing.FISH_BUTTON_S / 2, halt)
        if st == "catch" || st == "failed" { Fishing.fclick("fishingMinigameResultCloseButton", 0.1) }
        if st != "fish" { st = Fishing.waitState("fish", Fishing.FISH_BUTTON_S / 2, halt) }
        return st == "fish" || halt()
    }

    /// Buy what's asked for, his choices showing. False only on Stop.
    func buyNow(_ halt: () -> Bool) -> Bool {
        guard let (item, amount) = toBuy else { return !halt() }
        var got = Fishing.buy(halt, item: item, amount: amount, say)
        if got == Fishing.UNCONFIRMED && !halt() {           // points didn't go down: once more
            Fishing.press("e")
            got = Fishing.nap(0.3, halt) && Fishing.talked(halt) ? Fishing.buy(halt, item: item, amount: amount, say)
                : Fishing.UNCONFIRMED
        }
        if halt() { return false }
        toBuy = nil                              // one go per ask, bought or not
        if got == Fishing.UNCONFIRMED {
            got = nil
            rejoin = "fish points did not go down after buying \(item) twice"
            failsafe("\(rejoin!): rejoining")
        }
        bought = .some(got)
        if got == nil { say("ERROR buy_failed item=\"\(item)\"") }
        return rejoin == nil
    }

    /// Reset, walk to Flarg, buy (no selling, the fish count carries on), back to the spot and cast.
    @discardableResult
    func buyTrip(_ halt: () -> Bool, item: String = "Lucky Potion", amount: Int = 250) -> Bool {
        toBuy = (item, amount)
        atSpot = false
        lineOut = false
        defer { toBuy = nil }
        return toSpot(halt, selling: false)
    }

    func foiled(_ halt: () -> Bool, _ how: String) -> Bool {
        say("WARN catch_failed \(how)")
        lineOut = false
        return pause || hold ? true : cast(halt)
    }

    /// Wait up to `wait` s for a bite and land it. False if stopped.
    func step(_ halt: () -> Bool, _ wait: Double = 8.0) -> Bool {
        if rejoin != nil { return !halt() }      // the app rejoins first
        if !atSpot { return toSpot(halt) }
        if (pause || hold) && !lineOut { return !halt() }        // wait for items / merchant to finish
        if recast {
            recast = false
            Fishing.fclick("fishingMinigameResultCloseButton", 0.1)
            return cast(halt)
        }
        if Fishing.bitten(wait, halt, idle) {
            guard let clicks = Fishing.reel(halt) else {
                if mono() - castAt < Fishing.NO_BITE_S {
                    if castAt != unbarred {                       // once per cast, not every look
                        unbarred = castAt
                        say("WARN bite_no_bar peak=\(Fishing.peak) needs=\(Fishing.cutoff(idle))")
                    }
                    return !halt()
                }
                say("WARN bite_no_bar_timeout wait_s=\(Int(Fishing.NO_BITE_S))")
                return noBite(halt)
            }
            let landedOpt = Fishing.closeCatch(halt)
            if halt() { return false }
            guard var landed = landedOpt else { return false }
            stage = 0
            dry = 0
            if landed == "failed" { return foiled(halt, "reel_clicks=\(clicks)\(Fishing.reelInfo)") }
            lostRun = landed == "lost" ? lostRun + 1 : 0
            if landed == "lost" && lostRun >= Fishing.LOST_RUN {
                if lostRun == Fishing.LOST_RUN {
                    say("WARN catch_window_unseen lost_run=\(Fishing.LOST_RUN) reels_count_as_catch=true")
                }
                Fishing.fclick("fishingMinigameResultCloseButton", 0.1)
                landed = "caught"
            }
            if landed == "lost" && Fishing.windowState() == "line" {
                say("WARN catch_window_missing reel_clicks=\(clicks) line_out=true")
                return true                               // casting now would press Exit
            }
            if landed == "lost" {
                say("WARN catch_lost reel_clicks=\(clicks)")
                lineOut = false
                return pause || hold ? true : cast(halt)
            }
            caught += 1
            sinceSell += 1
            say("catch n=\(caught) reel_clicks=\(clicks)" + (sellEvery > 0 ? " bag=\(sinceSell)/\(sellEvery)" : ""))
            if hold || (sellEvery > 0 && sinceSell >= sellEvery) || shopTrip() {
                atSpot = false
                lineOut = false
                return true
            }
            if pause {
                lineOut = false
                say("cast_paused until=sc_br")
                return true
            }
            if !fishButton(halt) { return noBite(halt, "no Fish button \(Int(Fishing.FISH_BUTTON_S)) s after the catch") }
            return cast(halt)
        }
        if halt() { return false }
        let st = Fishing.windowState()
        if st == "failed" {
            Fishing.fclick("fishingMinigameResultCloseButton", 0.1)
            return foiled(halt, "when=before_reel")
        }
        if st == "catch" {                               // the catch window came after closeCatch gave up on it
            Fishing.fclick("fishingMinigameResultCloseButton", 0.1)
            caught += 1
            sinceSell += 1
            say("catch n=\(caught) late=true")
            lineOut = false
            return pause || hold ? true : cast(halt)
        }
        if Points.dialogueUp() {                        // Mari, Jake... talked over the Fishing window
            say("WARN dialogue_over_fishing then=leave")
            Points.leaveDialogue(skip: true)
            return lineOut || pause || hold ? !halt() : cast(halt)
        }
        if st == "fish" && Fishing.nap(0.3, halt) && Fishing.windowState() == "fish" {
            if pause || hold {
                lineOut = false
                return true
            }
            dry += 1
            if dry > Fishing.DRY_CASTS {
                dry = 0
                return fullBag(Fishing.bagFull() ? nil : "the line would not go out \(Fishing.DRY_CASTS + 1) times")
            }
            say("WARN line_not_out dry=\(dry)/\(Fishing.DRY_CASTS)")
            return cast(halt)
        }
        if st == nil && !lineOut && noMenu(halt) {      // line out: wait for the fish, no step or reset
            if nudged {                                  // once per walk: the second time, walk again
                say("WARN fish_menu_missing then=walk_to_spot")
                lostWalks += 1
                if lostWalks >= 2 {                      // twice off the spot: try the other walk speed
                    lostWalks = 0
                    let vip = isVIPWalk
                    (shopRoute, spotRoute) = vip ? (Fishing.TO_SHOP_FREE, Fishing.TO_SPOT_FREE) : (Fishing.TO_SHOP, Fishing.TO_SPOT)
                    say("WARN spot_missed_twice then=\(vip ? "no_vip" : "vip")_walks hint=\"check the VIP setting\"")
                    report?("Missed the fishing spot twice: walking at \(vip ? "normal" : "VIP") speed now. Check the VIP switch "
                            + "(on only if you own the VIP pass; VIP+ alone does not walk faster)")
                }
                atSpot = false
                lineOut = false
                return !halt()
            }
            nudged = true
            say("WARN fish_menu_missing then=w_200ms")
            Fishing.press("w", hold: 0.2)                // nudged off the pad: a step brings the menu back
            if !Fishing.nap(0.5, halt) { return false }
            if Fishing.windowState() == "fish" { return cast(halt) }
            return !halt()
        }
        if mono() - castAt < Fishing.NO_BITE_S { return !halt() }
        return noBite(halt)
    }

    /// No fishing window at all on three looks in a row (a moment's blank is just a redraw).
    func noMenu(_ halt: () -> Bool) -> Bool {
        for _ in 0..<3 {
            if Fishing.windowState() != nil || !Fishing.nap(0.15, halt) { return false }
        }
        return true
    }

    /// Nothing bit for NO_BITE_S: recast, walk back to the spot or sell, in turn.
    func noBite(_ halt: () -> Bool, _ why: String? = nil) -> Bool {
        if pause || hold {
            say("WARN no_bite wait_s=\(Int(Fishing.NO_BITE_S)) waiting_for=\(pause ? "sc_br" : "merchant") then=reel_in")
            return reelIn(halt)
        }
        stage = (stage + 1) % 4
        say("no_bite_icon stage=\(stage) idle=\(idle) peak=\(Fishing.peak) needs=\(Fishing.cutoff(idle))")
        let first = why ?? "no bite in \(Int(Fishing.NO_BITE_S)) s", again = why.map { $0 + " again" } ?? "still no bite"
        failsafe([1: first + ": casting again", 3: first + ": casting again", 2: again + ": walking back to the spot",
                  0: again + ": a full bag looks like this - selling"][stage] ?? "",
                 send: !(why != nil && (stage == 1 || stage == 3)))        // a missed Fish button only recasts: log only
        Fishing.fclick("fishingMinigameResultCloseButton", 0.1)     // shut any leftover window first
        if stage == 1 || stage == 3 {
            if !Fishing.nap(1.0, halt) { return false }
            return cast(halt, zoom: zoomed ? 0.0 : nil)
        }
        atSpot = false
        return true
    }
}
