import Foundation

/// Stella's cauldron: find a recipe, add ingredients, Craft, and read the result, each step checked by sight (crafter.py).
enum Crafter {
    static let OPEN_S = 3.0              // screen to show after E
    static let STEP_S = 2.0              // click result to show
    static let SAY_S = 3.0               // message under the window
    static let COUNTDOWN_S = 8.0         // the warning counts down 5 s first
    static let TRIES = 3
    static let CLICK_TRAVEL_S = 0.1
    static let HOVER_S = 0.08            // so Roblox sees the hover
    static let TWICE_GAP_S = 0.06
    static let AUTO_TINT = 22.0          // Auto's tint lifts green over red by ~45
    static let TOAST_S = 1.5
    static let BADGE = (111, 181, 255)   // notification text blue
    static let BADGE_TOL = 14
    static let BADGE_INK = 0.0005        // share of that blue before reading
    static let OCR_EVERY_S = 0.5         // rate limit; else the last answer stands
    static let CRAFTED = "[ct][rf]?[aof]{1,2}ft"         // OCR reads: crofted, trafted, cfaft
    static let CRAFTABLE = ["Heavenly Potion", "Godlike Potion", "Potion of Bound", "Warp Potion", "Godly Potion (Zeus)",
                            "Godly Potion (Poseidon)", "Godly Potion (Hades)", "Fortune Potion I", "Fortune Potion II",
                            "Fortune Potion III", "Haste Potion I", "Haste Potion II", "Haste Potion III", "Jewelry Potion",
                            "Zombie Potion", "Diver Potion", "Rage Potion", "Forbidden Potion I", "Forbidden Potion II",
                            "Forbidden Potion III", "Void Heart"]
    static let GODLY: [String: (Int, Int, Int)] = ["Godly Potion (Zeus)": (251, 249, 6),
                                                   "Godly Potion (Poseidon)": (2, 239, 251),
                                                   "Godly Potion (Hades)": (187, 12, 15)]    // same name: told apart by colour
    static let COLOUR_TOL = 70
    static let WARNINGS = 4              // Add Everything can bring its own warning and a "will be consumed" one
    static let LATE_WARN_S = 1.0         // a warning can follow the done message
    static let TICK_DIFF = 12.0          // mean change of the Don't show again box once ticked
    static let FILL_STEP = 15.0          // Auto's tint moving this much after a press counts as a change
    static let STEADY_N = 3, STEADY_S = 10.0     // reads that must agree on a still screen before Auto is trusted
    static let STILL = 20.0              // ... and how far those raw colours may differ

    // walks from spawn, after the Collection camera squaring (RoutesData, from craftpath.py)
    static let ROUTE = RoutesData.ROUTE, ROUTE_FREE = RoutesData.ROUTE_FREE
    /// Abyssal Hunter with VIP walks faster: the same path, retimed for it.
    static let ROUTE_ABYSSAL = RoutesData.ROUTE_ABYSSAL
    /// The cauldron walk without its E, then to Stella herself, a step back and west (Quest Board deliveries).
    static let STELLA = RoutesData.STELLA
    /// Spawn to Fischl, the daily shop under the tree by the three tents.
    static let FISCHL = RoutesData.FISCHL, FISCHL_FREE = RoutesData.FISCHL_FREE
    /// Spawn to the Memory Match stand; no VIP walks D for longer.
    static let MEMORY = RoutesData.MEMORY, MEMORY_FREE = RoutesData.MEMORY_FREE

    /// No VIP walks 1.25x as long, Abyssal Hunter 2/3 as long (only for routes with no timed jumps).
    static func slow(_ route: Fishing.Route, _ k: Double = 1.25) -> Fishing.Route {
        route.map { ((($0.0 * k) * 10000).rounded() / 10000, $0.1, $0.2) }
    }

    static var lastShot: Data?           // PNG of the last crafted notification
    static var lastWords = ""            // blue notification words that weren't a crafted one
    private static var seen = (0.0, false)

    typealias Box = (Double, Double, Double, Double)
    typealias Point = (Double, Double)

    /// Screen boxes and click points of the crafting screen, from the client's size.
    struct Layout {
        var close: Point, search: Point, list: Box, left: Box, open: Point, auto: Box, bar: Box
        var window: Box, title: Box, shut: Point, rows: Box, everything: Point, craft: Point
        var confirm: Point, confirmBox: Box, dontShow: Point, dontShowBox: Box, lines: Box, messages: Box, toasts: Box
    }

    /// The biggest box of width/height `ratio` inside w x h.
    static func fit(_ w: Double, _ h: Double, _ ratio: Double) -> (Double, Double) { (min(w, h * ratio), min(h, w / ratio)) }

    static func layout() -> Layout {
        let c = Game.clientBox(0, 0, 1, 1)
        let l = Double(c.l), t = Double(c.t), W = Double(c.w), H = Double(c.h)
        // recipe list, right
        let (fw, fh) = fit(0.25 * W, 0.7 * H, 0.635)
        let px = l + 0.975 * W - fw, py = t + 0.5 * H - fh / 2
        let th = 0.05 * fh
        let close = (px + 0.994 * fw - th / 2, py + th / 2)
        let lw = 0.98 * fw, lh = 0.885 * fh
        let lx = px + (fw - lw) / 2, ly = py + 0.995 * fh - lh
        let sw = 0.95 * lw, sh = 0.04 * lh
        let sx = lx + (lw - sw) / 2, sy = ly + 0.01 * lh
        let search = (sx + 0.535 * sw, sy + sh / 2)
        let hw = 0.98 * lw, hh = 0.947 * lh
        let list = (lx + (lw - hw) / 2, ly + lh - hh, lx + (lw + hw) / 2, ly + lh)
        // picked recipe, left
        let (gw, gh) = fit(0.25 * W, 0.6 * H, 0.726)
        let gx = l + 0.025 * W, gy = t + 0.5 * H - gh / 2
        let left = (gx, gy, gx + gw, gy + 0.415 * gh)
        let cw = 0.96 * gw, ch = 0.46 * gh
        let cx = gx + (gw - cw) / 2, cy = gy + 0.985 * gh - ch
        let bh = 0.125 * ch
        let by = cy + 0.95 * ch - bh / 2
        let open = (cx + 0.345 * cw, by)
        let auto = (cx + 0.69 * cw, by - bh / 2, cx + 0.97 * cw, by + bh / 2)
        let bar = (cx, by - 0.75 * bh, cx + cw, by + 0.75 * bh)
        // Add Ingredients window, middle
        let (iw, ih) = fit(0.3 * W, 0.3 * H, 1.5)
        let ix = l + (W - iw) / 2, iy = t + (H - ih) / 2
        let mx = ix + iw / 2
        let tb = 0.075 * ih
        let vw = 0.99 * 0.99 * iw, vh = 0.95 * 0.8 * ih
        let vy = iy + 0.09 * ih + 0.025 * 0.8 * ih
        let bw = 0.99 * iw, bb = 0.085 * ih
        let y = iy + 0.99 * ih - bb / 2
        let pt = iy + 0.09 * ih, ph = 0.9 * ih, pw = 0.99 * iw
        let qy = pt + 0.8375 * ph, qw = 0.9 * pw, qh = 0.125 * ph
        let kh = 0.075 * ih
        return Layout(close: close, search: search, list: list, left: left, open: open, auto: auto, bar: bar,
                      window: (ix, iy, ix + iw, iy + ih), title: (ix, iy, ix + iw, iy + tb),
                      shut: (ix + 0.994 * iw - tb / 2, iy + tb / 2), rows: (mx - vw / 2, vy, mx + vw / 2, vy + vh),
                      everything: (mx - 0.25 * bw, y), craft: (mx + 0.25 * bw, y),
                      confirm: (mx + 0.2675 * qw, qy), confirmBox: (mx + 0.0425 * qw, qy - qh / 2, mx + 0.4925 * qw, qy + qh / 2),
                      dontShow: (mx - 0.3625 * iw + kh / 2, iy + 0.7 * ih),
                      dontShowBox: (mx - 0.3625 * iw + kh / 2 - 0.3 * kh, iy + 0.7 * ih - 0.3 * kh,
                                    mx - 0.3625 * iw + kh / 2 + 0.3 * kh, iy + 0.7 * ih + 0.3 * kh),
                      lines: (cx, cy, cx + cw, by - 0.75 * bh),
                      messages: (l + 0.275 * W, t + 0.7 * H, l + 0.725 * W, t + 0.87 * H),
                      toasts: (l + 0.795 * W, t + 0.399 * H, l + 0.994 * W, t + 0.899 * H))
    }

    static func ibox(_ b: Box) -> IBox { IBox(Int(b.0), Int(b.1), Int(b.2), Int(b.3)) }

    /// OCR rows of a picture, in its own pixels.
    /// fast: Vision's quick reader (~6 ms against ~1 s and 180 ms of CPU), good for "is this window up?" words; it can
    /// drop a tier's III or a count's "/", so names and numbers use the accurate one.
    static func ocr(_ img: RGBImage, fast: Bool = false) -> [Selector.Line] { Selector.rows(OCR.read(img, fast: fast)) }

    /// Text rows (text, x, y) on screen inside a box. Small windows are blown up first.
    static func read(_ box: Box, fast: Bool = false) -> [Selector.Line] {
        let b = ibox(box)
        var img = Screen.grab(b)
        if img.isEmpty { return [] }
        let k = min(2.0, max(1.0, 1440.0 / Double(max(1, Game.clientBox(0, 0, 1, 1).h))))
        if k > 1 { img = img.resized(Int(Double(img.width) * k), Int(Double(img.height) * k)) }
        return ocr(img, fast: fast).map { Selector.Line(text: $0.text, x: b.l + Int(Double($0.x) / k), y: b.t + Int(Double($0.y) / k)) }
    }

    static func text(_ box: Box, fast: Bool = false) -> String { read(box, fast: fast).map { $0.text }.joined(separator: " ").lowercased() }

    /// The row that reads as `name` (a tier mark may lead it), or nil. A longer name (... II) doesn't count.
    static func named(_ lines: [Selector.Line], _ name: String) -> Selector.Line? {
        let want = Selector.squash(name)
        if let hit = lines.first(where: { Selector.squash($0.text).hasSuffix(want) }) { return hit }
        return lines.first { line in
            let s = Selector.squash(line.text)
            return s.count <= want.count + 1 && SequenceMatcher(want, s).ratio() >= 0.88
        }
    }

    /// check() until it gives something, about every 0.3 s for `seconds`. nil if it never does or on halt.
    static func until<T>(_ check: () -> T?, _ seconds: Double, _ halt: () -> Bool) -> T? {
        let pace = max(Game.PACE, 0.1)
        let end = mono() + seconds * Game.LIMIT          // real seconds: slow reads don't stretch it
        while true {
            let t0 = mono()
            if let v = check() { return v }
            if halt() || t0 >= end { return nil }
            Game.paced(max(0.1, 0.3 - (mono() - t0) / pace))                   // a slow read already waited
        }
    }

    static func untilTrue(_ check: () -> Bool, _ seconds: Double, _ halt: () -> Bool) -> Bool {
        until({ check() ? true : nil }, seconds, halt) ?? false
    }

    @discardableResult
    static func click(_ at: Point, twice: Bool = false) -> Bool {
        let x = Int(at.0), y = Int(at.1)
        var ok = Input.click(x, y, park: false, settle: HOVER_S, travel: CLICK_TRAVEL_S)
        if ok && twice {                                   // a lone click is often missed
            rest(TWICE_GAP_S)
            ok = Input.click(x, y, park: false, settle: 0, travel: 0)
        }
        rest(0.05)
        return ok
    }

    // polled every 0.3 s: the quick reader
    static func screenUp() -> Bool { Fuzzy.has(text(layout().bar, fast: true), "recipe") }
    static func windowUp() -> Bool { Fuzzy.has(text(layout().title, fast: true), "ingredient") }
    static func warningUp() -> Bool { Fuzzy.has(text(layout().window, fast: true), "warning") }
    static func messages() -> [String] { read(layout().messages, fast: true).map { $0.text } }

    /// Press E at the cauldron until its crafting screen shows.
    static func openCauldron(_ halt: () -> Bool) -> Bool {
        if screenUp() { return true }
        for _ in 0..<TRIES {
            if halt() || Roblox.takeForeground() == nil { return false }
            Input.keyDown("e")
            Game.paced(0.1)
            Input.keyUp("e")
            if untilTrue(screenUp, OPEN_S, halt) { return true }
        }
        return false
    }

    /// The name the list shows: the three Godly Potions all read "Godly Potion".
    static func base(_ name: String) -> String { GODLY[name] != nil ? "Godly Potion" : name }

    /// Share of a box's pixels near a colour.
    static func share(_ box: Box, _ rgb: (Int, Int, Int)) -> Double {
        let img = Screen.grab(ibox(box))
        if img.isEmpty { return 0 }
        var n = 0
        for i in 0..<img.count {
            let r = Int(img.px[i * 3]), g = Int(img.px[i * 3 + 1]), b = Int(img.px[i * 3 + 2])
            if max(abs(r - rgb.0), abs(g - rgb.1), abs(b - rgb.2)) <= COLOUR_TOL { n += 1 }
        }
        return Double(n) / Double(img.count)
    }

    /// Is this box the godly potion `name`: more of its colour than of either brother's?
    static func ours(_ box: Box, _ name: String) -> Bool {
        guard let c = GODLY[name] else { return false }
        let mine = share(box, c)
        return mine > 0.002 && GODLY.allSatisfy { $0.key == name || mine > share(box, $0.value) }
    }

    /// The first n recipe boxes in the list, top down: full width, each 0.195 of the list's height, 0.02 apart.
    static func boxes(_ n: Int = 3) -> [Box] {
        let (l, t, r, b) = layout().list
        let w = r - l, h = b - t
        return (0..<n).map { k in
            (l + 0.015 * w, t + Double(k) * 0.215 * h, r - 0.015 * w, t + Double(k) * 0.215 * h + 0.195 * h)
        }
    }

    private static func god(_ name: String) -> String {
        Selector.squash(name.components(separatedBy: "(").dropFirst().first ?? "")
    }

    /// A Godly Potion's row: by its god's name if read, else by its colour; nil if unclear.
    static func godlyRow(_ lines: [Selector.Line], _ name: String) -> Selector.Line? {
        let g = god(name)
        if let hit = lines.first(where: { Fuzzy.has($0.text, "godly potion") && Fuzzy.has($0.text, g) }) {
            return hit
        }
        for b in boxes() where ours(b, name) {
            return Selector.Line(text: name, x: Int((b.0 + b.2) / 2), y: Int((b.1 + b.3) / 2))
        }
        return nil
    }

    /// Is the picked recipe on the left this Godly Potion (its god's name read, or its colour)?
    static func godlyLeft(_ name: String) -> Bool {
        let text = read(layout().left).map { $0.text }.joined(separator: " ")
        return Fuzzy.has(text, "godly potion") && (Fuzzy.has(text, god(name)) || ours(layout().left, name))
    }

    /// The search for exactly `name`, both ends pinned (symbols typed as themselves).
    static func term(_ name: String) -> String { Fuzzy.exact(name) }

    /// Search `name`, click it in the list, and wait for it to show on the left. True once picked.
    static func findRecipe(_ name: String, _ halt: () -> Bool, _ say: (String) -> Void = { Log.out($0) }) -> Bool {
        let godly = GODLY[name] != nil, shown = base(name)
        let two = boxes(2)                                  // exact search: top rows only
        let top = (two[0].0, two[0].1, two[1].2, two[1].3)
        let find: () -> Selector.Line? = godly ? { godlyRow(read(layout().list), name) } : { named(read(top), shown) }
        let picked: () -> Bool = godly ? { godlyLeft(name) } : { named(read(layout().left), shown) != nil }
        for go in 0..<TRIES {
            if halt() || !click(layout().search, twice: true) { return false }
            let t = term(shown)
            // no $ for Godly: brothers may carry the god's name. Typed after a miss: a late paste or an uncleared
            // box leaves other text there
            let text = godly ? String(t.dropLast()) : t
            if go > 0 { Input.typeKeys(text) } else { Input.typeTerm(text) }
            Input.tap("enter")
            Game.paced(0.4)
            guard let row = until(find, STEP_S, halt) else {
                say("WARN recipe_missing item=\"\(name)\" attempt=\(go + 1)/\(TRIES)")
                continue
            }
            click((Double(row.x), Double(row.y)), twice: true)
            if untilTrue(picked, STEP_S, halt) { return true }
            say("WARN recipe_not_opened item=\"\(name)\" attempt=\(go + 1)/\(TRIES)")
        }
        return false
    }

    /// Middle colour of a button's see-through fill, its white words and border left out.
    static func fill(_ box: Box) -> (Double, Double, Double)? {
        let img = Screen.grab(ibox(box))
        var rs = [Int](), gs = [Int](), bs = [Int]()
        for i in 0..<img.count {
            let r = Int(img.px[i * 3]), g = Int(img.px[i * 3 + 1]), b = Int(img.px[i * 3 + 2])
            if min(r, g, b) < 215 { rs.append(r); gs.append(g); bs.append(b) }
        }
        if rs.count <= 20 { return nil }
        func median(_ v: [Int]) -> Double {
            let s = v.sorted(), n = s.count
            return n % 2 == 1 ? Double(s[n / 2]) : Double(s[n / 2 - 1] + s[n / 2]) / 2
        }
        return (median(rs), median(gs), median(bs))
    }

    typealias RGB = (Double, Double, Double)

    /// (state, tint, raw) of Auto: state is "off", "add" (green), "craft" (teal-blue) or nil. Auto's fill minus
    /// Open Recipe's, so the backdrop cancels.
    static func readAuto() -> (String?, RGB?, [Double]?) {
        let o = layout()
        let a = o.auto, ox = o.open.0
        let half = (a.2 - a.0) / 2
        guard let auto = fill(a), let ref = fill((ox - half, a.1, ox + half, a.3)) else { return (nil, nil, nil) }
        let tint = (auto.0 - ref.0, auto.1 - ref.1, auto.2 - ref.2)
        let (r, g, b) = tint
        let state = g - r < AUTO_TINT ? "off" : (b - r > 0.4 * (g - r) ? "craft" : "add")
        return (state, tint, [auto.0, auto.1, auto.2, ref.0, ref.1, ref.2])
    }

    static func autoState() -> String? { readAuto().0 }

    /// Is Auto teal-blue (auto add + auto craft)?
    static func autoOn() -> Bool { autoState() == "craft" }
    /// Is Auto green (auto add only)? A press from there turns auto craft on too.
    static func autoAddOn() -> Bool { autoState() == "add" }

    /// (state, tint) once reads agree on a still screen, else (nil, nil). Flashing lights can fake the colour.
    static func steady(_ halt: () -> Bool) -> (String?, RGB?) {
        var seen = [(String?, RGB?, [Double]?)]()
        let end = mono() + STEADY_S * Game.LIMIT
        while !halt() && mono() < end {
            seen.append(readAuto())
            if seen.count > STEADY_N { seen.removeFirst() }
            if seen.count == STEADY_N, let first = seen[0].0, seen.allSatisfy({ $0.0 == first }) {
                let raws = seen.compactMap { $0.2 }
                if raws.count == STEADY_N {
                    let spread = (0..<6).map { i in raws.map { $0[i] }.max()! - raws.map { $0[i] }.min()! }.max()!
                    if spread <= STILL { return (seen.last!.0, seen.last!.1) }
                }
            }
            Game.paced(0.3)
        }
        return (nil, nil)
    }

    /// Press Auto until blue. Never pressed when already blue or unsure. Green that moved after a press counts as
    /// blue, since pressing again would turn it off.
    static func turnAutoOn(_ halt: () -> Bool) -> Bool {
        let a = layout().auto
        let at = ((a.0 + a.2) / 2, (a.1 + a.3) / 2)
        Game.paced(0.5)              // Auto may briefly show the last recipe's colour
        for _ in 0..<(TRIES + 1) {
            var (s, tint) = steady(halt)
            if s == "craft" { return true }
            guard let state = s else { return false }           // can't tell: left as it is
            if state == "off" {                                 // the first press is auto add
                if halt() || !click(at) { return false }
                if untilTrue(warningUp, 1.0, halt) { _ = warned(halt) }     // "add everything with Auto?" prompt
                (s, tint) = steady(halt)
                if s == "craft" { return true }
                if s != "add" { continue }                      // the click was lost
            }
            if halt() || !click(at) { return false }            // green: once more for auto craft
            let (now, after) = steady(halt)
            if now == "craft" { return true }
            if now == "add", let t = tint, let n = after,
               max(abs(n.0 - t.0), abs(n.1 - t.1), abs(n.2 - t.2)) > FILL_STEP { return true }   // moved: blue here
            if now == nil { return false }
            // "off": the press turned it off, try again; "add" unmoved: the click was lost
        }
        return false
    }

    /// Press Auto until it reads off (blue -> off, green -> blue -> off); left as it is when it can't be read.
    static func turnAutoOff(_ halt: () -> Bool) -> Bool {
        let a = layout().auto
        let at = ((a.0 + a.2) / 2, (a.1 + a.3) / 2)
        for _ in 0..<(TRIES + 2) {
            let s = steady(halt).0
            if s == "off" { return true }
            if s == nil || halt() || !click(at) { return false }
        }
        return false
    }

    /// Open Recipe until the Add Ingredients window shows.
    static func openRecipe(_ halt: () -> Bool) -> Bool {
        for _ in 0..<TRIES {
            if windowUp() { return true }
            if halt() || !click(layout().open) { return false }
            if untilTrue(windowUp, STEP_S, halt) { return true }
        }
        return false
    }

    /// Answer the warning's countdown: wait for its right button to stop counting, then press it.
    static func warned(_ halt: () -> Bool) -> Bool {
        // the countdown "( 5 )" ... "( 1 )" comes first
        untilTrue({ text(layout().confirmBox, fast: true).contains("add") }, COUNTDOWN_S, halt) && click(layout().confirm)
    }

    /// Press Craft: "crafted", "not enough", or nil if nothing was said; the notification picture goes in lastShot.
    static func craft(_ name: String, _ halt: () -> Bool) -> String? {
        lastShot = nil
        if halt() || !click(layout().craft) { return nil }
        let answer = { () -> String? in
            if craftedSeen(name) { return "crafted" }
            let said = messages().filter { !Fuzzy.has($0, "everything") }   // Add Everything's is older
            if said.isEmpty { return nil }
            return said.contains { Fuzzy.has($0, "crafted") } ? "crafted" : "not enough"
        }
        let got = until(answer, SAY_S, halt)
        if got == "crafted" {
            _ = untilTrue({ craftedSeen(name) }, TOAST_S, halt)
            lastShot = toastPNG()
        }
        return got
    }

    /// PNG of the bottom-right notifications, or nil.
    static func toastPNG() -> Data? {
        let img = Screen.grab(ibox(layout().toasts))
        return img.isEmpty ? nil : img.png()
    }

    /// Pick `item`, turn its Auto on, Add Everything and Craft: "crafted", "added" (not done yet), or nil.
    static func autoStart(_ halt: () -> Bool, _ item: String = "Heavenly Potion",
                          _ say: (String) -> Void = { Log.out($0) }) -> String? {
        var took = [String](), t0 = mono()
        func step(_ name: String) {
            took.append(String(format: "%@_s=%.1f", name, mono() - t0))
            t0 = mono()
        }
        func done(_ msg: String) { say(took.isEmpty ? msg : msg + " " + took.joined(separator: " ")) }
        if !findRecipe(item, halt, say) {
            say("ERROR recipe_not_found item=\"\(item)\"")
            return nil
        }
        step("recipe")
        if !turnAutoOn(halt) {
            done("ERROR auto_not_blue item=\"\(item)\"")
            return nil
        }
        step("auto")
        if !openRecipe(halt) {
            done("ERROR recipe_open_failed item=\"\(item)\" middle=\"\(text(layout().window).prefixed(80))\" "
                 + "buttons=\"\(text(layout().bar).prefixed(40))\"")
            return nil
        }
        step("open")
        if !everything(halt, say) { say("WARN add_all_unconfirmed item=\"\(item)\"") }
        step("add_all")
        var short = shortLines()
        if !short.isEmpty {                                 // Add Everything by hand fills them: pressed again
            say("WARN recipe_short item=\"\(item)\" lines=\"\(short)\" retry=add_all")
            _ = everything(halt, say)
            short = shortLines()
            if !short.isEmpty { say("recipe_short item=\"\(item)\" lines=\"\(short)\"") }
        }
        let got = craft(item, halt)
        step("craft")
        if got == "crafted" {
            done("auto_start_crafted item=\"\(item)\"")
            return "crafted"
        }
        done("auto_start_added item=\"\(item)\" crafted=false")
        return halt() ? nil : "added"
    }

    /// The cauldron keeps one recipe's Auto at a time: pick `item` again and turn its Auto back on.
    @discardableResult
    static func autoBack(_ halt: () -> Bool, _ item: String = "Heavenly Potion",
                         _ say: (String) -> Void = { Log.out($0) }) -> Bool {
        if windowUp() { click(layout().shut) }
        if findRecipe(item, halt, say) && turnAutoOn(halt) {
            say("auto_back_on item=\"\(item)\"")
            return true
        }
        if !halt() { say("ERROR auto_back_failed item=\"\(item)\"") }
        return false
    }

    /// Pick `item` again and turn its Auto off.
    @discardableResult
    static func autoOff(_ halt: () -> Bool, _ item: String, _ say: (String) -> Void = { Log.out($0) }) -> Bool {
        if windowUp() { click(layout().shut) }
        return findRecipe(item, halt, say) && turnAutoOff(halt)
    }

    /// Tick Don't show again, checked by sight: a click the game missed leaves the box as it was.
    static func tick(_ halt: () -> Bool) -> Bool {
        let grab = { Screen.grab(ibox(layout().dontShowBox)) }
        let before = grab()
        let changed = { () -> Bool in
            let now = grab()
            guard now.width == before.width, now.height == before.height, !now.px.isEmpty else { return false }
            var d = 0
            for i in 0..<now.px.count { d += abs(Int(now.px[i]) - Int(before.px[i])) }
            return Double(d) / Double(now.px.count) > TICK_DIFF
        }
        for _ in 0..<2 {
            if halt() || !click(layout().dontShow) { return false }
            if before.isEmpty { return true }                  // can't see it: trust the click
            if untilTrue(changed, 0.6, halt) { return true }
        }
        return false
    }

    /// Add Everything, answering each warning it brings: its own with Don't show again ticked, so it never asks
    /// again, and any "... will be consumed" one. True once it says it's done with no warning left up.
    static func everything(_ halt: () -> Bool, _ say: (String) -> Void = { Log.out($0) }) -> Bool {
        if halt() || !click(layout().everything) { return false }
        let finished = { messages().contains { Fuzzy.has($0, "completed") } }
        for _ in 0..<WARNINGS {
            let got = until({ warningUp() ? "warn" : (finished() ? "done" : nil) }, SAY_S, halt)
            if got == "done" && !untilTrue(warningUp, LATE_WARN_S, halt) { return true }
            guard let g = got else { return false }
            if g == "warn" {
                let words = text(layout().window)
                say("add_all_warning text=\"\(words.prefixed(100))\"")
                if Fuzzy.has(words, "again") && !tick(halt) { say("WARN dont_show_again_not_ticked") }
                if !warned(halt) { return false }
            }
        }
        return false
    }

    /// (name, have, need) per Recipe panel line; OCR gives the name and its ( have / need ) as rows at one height.
    static func recipeLines(_ rows: [Selector.Line]) -> [(String, Int, Int)] {
        var counts = [(Int, Int, Int)](), names = [(String, Int)]()
        for r in rows {
            let t = r.text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")
            if let m = Re.search("\\(?\\s*(\\d+)\\s*/\\s*(\\d+)\\s*\\)?", t), let have = Int(m[1] ?? ""), let need = Int(m[2] ?? "") {
                counts.append((have, need, r.y))
            } else {
                names.append((r.text, r.y))
            }
        }
        return counts.map { have, need, y in
            let name = names.min { abs($0.1 - y) < abs($1.1 - y) }
            return (name.map { abs($0.1 - y) < 15 ? $0.0 : "?" } ?? "?", have, need)
        }
    }

    /// Recipe panel lines still short, as "Speed Potion 423/1000"; "" when all are full or none were read.
    static func shortLines() -> String {
        recipeLines(read(layout().lines)).filter { $0.1 < $0.2 }.map { "\($0.0) \($0.1)/\($0.2)" }
            .joined(separator: ", ")
    }

    /// Rows (every 2nd pixel) holding the notification blue, or nil if there's too little of it.
    static func blueRows(_ img: RGBImage) -> [Int]? {
        var rows = [Int](), hits = 0, looked = 0
        for y in stride(from: 0, to: img.height, by: 2) {
            var any = false
            for x in stride(from: 0, to: img.width, by: 2) {
                looked += 1
                let (r, g, b) = img.rgb(x, y)
                if max(abs(r - BADGE.0), abs(g - BADGE.1), abs(b - BADGE.2)) <= BADGE_TOL { hits += 1; any = true }
            }
            if any { rows.append(y) }
        }
        if looked == 0 || Double(hits) / Double(looked) < BADGE_INK { return nil }
        return rows
    }

    /// The notification lines around the blue, blown up when small, read and squashed.
    private static func toastText(_ img: RGBImage, _ rows: [Int]) -> String {
        guard let first = rows.first, let last = rows.last else { return "" }
        var crop = img.crop(0, max(0, first - 20), img.width, min(img.height, last + 20))
        if crop.height < 400 { crop = crop.resized(crop.width * 2, crop.height * 2) }   // small lower line: upscale
        return Selector.squash(ocr(crop).map { $0.text }.joined(separator: " "))
    }

    /// Potion named by a "crafted" notification, "" if unreadable, nil if none (other blue words go in lastWords).
    static func craftedName() -> String? {
        lastWords = ""
        let img = Screen.grab(ibox(layout().toasts))
        guard !img.isEmpty, let rows = blueRows(img) else { return nil }
        let text = toastText(img, rows)
        if Re.search(CRAFTED, text) == nil {
            lastWords = text
            return nil
        }
        let names = Set(CRAFTABLE.map(base) + Potions.POTIONS).sorted { $0.count > $1.count }
        return names.first { text.contains(Selector.squash($0)) } ?? ""
    }

    /// Cheap: is a bottom-right "Potion Crafted" notification for `name` up? OCR only when its blue is there.
    static func craftedSeen(_ name: String = "Heavenly Potion") -> Bool {
        let img = Screen.grab(ibox(layout().toasts))
        if img.isEmpty { return false }
        guard let rows = blueRows(img) else {
            seen = (0, false)
            return false
        }
        let now = mono()
        if now - seen.0 < OCR_EVERY_S { return seen.1 }
        let text = toastText(img, rows)
        let want = Selector.squash(base(name))
        // lower line unreadable: a "crafted" naming no other potion is ours
        let others = Potions.POTIONS.filter { Selector.squash($0) != want && text.contains(Selector.squash($0)) }
        let hit = Re.search(CRAFTED, text) != nil && (text.contains(want) || others.isEmpty)
        seen = (now, hit)
        return hit
    }

    /// Shut the Add Ingredients window and the screen with their X; true once the screen's gone.
    @discardableResult
    static func close(_ halt: () -> Bool) -> Bool {
        for _ in 0..<TRIES {
            if halt() { return false }
            if windowUp() { click(layout().shut) }
            if !screenUp() { return true }
            click(layout().close)
            if untilTrue({ !screenUp() }, STEP_S, halt) { return true }
        }
        return false
    }
}
