import Foundation

/// Finds a few key buttons by sight, once per window size, so every button of their window follows where they
/// really are (points.py's look/find). Rule boxes still work alone: sight only nudges them.
enum ButtonSight {
    static let SURE = 0.7                // sight score (the lower of edges and brightness) that counts as found
    static let REACH = 0.03              // how far from its rule spot a button is looked for, share of client height
    static let REACH_EXACT = 0.01        // same at a size with exact stored boxes
    static let SCALES: [Double] = stride(from: 0.8, through: 1.2501, by: 0.03).map { $0 }
    static let BUSY = 0.3                // a spot needs this share of the picture's edge detail (plain areas match anything)
    static let RETRY_S = 30.0            // a window that was not up is looked for again after this
    static let AGREE = 2.0               // px two looks may differ by (a window still sliding in moves more)
    static let SAME_PX = 3.0             // sight this close to the rule spot just confirms it
    /// window -> the part found by sight; its other buttons follow it
    static let SEEN_BY: [(String, String)] = [
        ("mainInterface", "mainInterfaceInventory"), ("inventory", "inventoryItemsTab"),
        ("auraStorage", "auraStorageAuraRegularTab"), ("fishingShop", "fishingShopSellTab"),
        ("fishingMinigameResult", "fishingMinigameResultHeaderLabel"),
        ("fishingMinigame", "fishingMinigamePromptWindowRoot"),
    ]
    static let KEEP_SHAPE = ["mainInterface"]     // the left buttons stay square when the rules stretch their boxes

    /// A decoded reference picture: the button's box inside it, and its grey levels.
    struct Picture { let l: Double, t: Double, w: Double, h: Double; let grey: Plane }

    private static let lock = NSRecursiveLock()
    private static var spots: [String: [String: [Double]]]?     // "WxH" -> by -> [x share, y share, scale]
    private static var tried = [String: Double]()
    private static var pictures = [String: [Picture]]()

    static func seenBy(_ name: String) -> String? {
        if ButtonsData.BUTTONS[name] != nil { return name }
        return SEEN_BY.first { name.hasPrefix($0.0) }?.1
    }

    private static func key(_ c: (x: Int, y: Int, w: Int, h: Int)) -> String { "\(c.w)x\(c.h)" }

    private static func allSpots() -> [String: [String: [Double]]] {
        if let s = spots { return s }
        var out = [String: [String: [Double]]]()
        if let stored = Settings.load()["seen"] as? [String: Any] {
            for (k, v) in stored {
                guard let d = v as? [String: Any] else { continue }
                out[k] = d.compactMapValues { ($0 as? [NSNumber])?.map { $0.doubleValue } }
            }
        }
        spots = out
        return out
    }

    /// Forget where sight found things (all, or one window's part), so they're looked for again.
    static func forget(_ name: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        var s = allSpots()
        let by = name.flatMap(seenBy)
        for k in s.keys { s[k] = s[k]?.filter { by != nil && $0.key != by } }
        spots = s
        tried = [:]
        Settings.save(["seen": s])
    }

    /// Where `by` was seen on a window of this size: [x share, y share, scale], or nil. `rule` is its rule box now:
    /// a spot found against other stored boxes is stale.
    static func spot(_ by: String, _ c: (x: Int, y: Int, w: Int, h: Int), _ rule: IBox) -> [Double]? {
        lock.lock()
        defer { lock.unlock() }
        guard var at = allSpots()[key(c)]?[by], at.count > 3, Int(at[3]) == rule.w else { return nil }
        if by == "fishingMinigameResultHeaderLabel" {        // always centred; junk's longer title looks 20 px off
            at[0] = (Double(rule.l + rule.r) / 2 - Double(c.x)) / Double(c.w)
        }
        return at
    }

    static func picturesOf(_ name: String) -> [Picture] {
        lock.lock()
        defer { lock.unlock() }
        if let p = pictures[name] { return p }
        let out: [Picture] = (ButtonsData.BUTTONS[name] ?? []).compactMap { p in
            guard let data = Data(base64Encoded: p.png.joined()), let img = RGBImage.decode(data) else { return nil }
            return Picture(l: p.l, t: p.t, w: p.w, h: p.h, grey: Plane(width: img.width, height: img.height, v: img.gray()))
        }
        pictures[name] = out
        return out
    }

    private static func scale(_ name: String, _ pic: Picture, _ b: (Double, Double, Double, Double), _ exact: Bool) -> (Double, Double) {
        let bw = b.2 - b.0, bh = b.3 - b.1
        if exact || !KEEP_SHAPE.contains(where: { name.hasPrefix($0) }) { return (bw / pic.w, bh / pic.h) }
        let k = (bw + bh) / (pic.w + pic.h)
        return (k, k)
    }

    /// Window sums of a plane, for the spread under a template anywhere.
    private struct Sums {
        let w: Int, h: Int
        var s1: [Double], s2: [Double]
        init(_ p: Plane) {
            w = p.width; h = p.height
            s1 = [Double](repeating: 0, count: (w + 1) * (h + 1))
            s2 = s1
            for y in 0..<h {
                var r1 = 0.0, r2 = 0.0
                for x in 0..<w {
                    let v = Double(p.v[y * w + x])
                    r1 += v; r2 += v * v
                    s1[(y + 1) * (w + 1) + x + 1] = s1[y * (w + 1) + x + 1] + r1
                    s2[(y + 1) * (w + 1) + x + 1] = s2[y * (w + 1) + x + 1] + r2
                }
            }
        }
        func variance(_ x: Int, _ y: Int, _ tw: Int, _ th: Int) -> Double {
            let n = Double(tw * th)
            func win(_ s: [Double]) -> Double {
                s[(y + th) * (w + 1) + x + tw] - s[y * (w + 1) + x + tw] - s[(y + th) * (w + 1) + x] + s[y * (w + 1) + x]
            }
            let m = win(s1) / n
            return win(s2) / n - m * m
        }
    }

    /// One picture at one scale: (score, button centre x, y) in the searched picture, or nil if it doesn't fit.
    private static func match(_ e: Plane, _ grey: Plane, _ sums: Sums, _ pic: Picture, _ kx: Double, _ ky: Double)
        -> (Double, Double, Double)? {
        let tw = pyRound(Double(pic.grey.width) * kx), th = pyRound(Double(pic.grey.height) * ky)
        if min(tw, th) < 6 || tw > e.width || th > e.height { return nil }
        let small = pic.grey.resized(tw, th)
        let tpl = Labels.edges(small, 1.0)
        guard var r = Match.map(e, tpl) else { return nil }
        let floor = BUSY * variance(tpl)
        for y in 0..<r.height {
            for x in 0..<r.width where sums.variance(x, y, tw, th) < floor { r[x, y] = -1 }
        }
        var best: Float = -1, bx = 0, by = 0
        for i in 0..<r.v.count where r.v[i] > best { best = r.v[i]; bx = i % r.width; by = i / r.width }
        if best <= -1 { return nil }
        let bright = Match.same(grey.crop(bx, by, bx + tw, by + th), small)    // brightness must agree too
        return (min(Double(best), bright), Double(bx) + (pic.l + pic.w / 2) * kx, Double(by) + (pic.t + pic.h / 2) * ky)
    }

    private static func variance(_ p: Plane) -> Double {
        let m = p.mean()
        var s = 0.0
        for v in p.v { let d = Double(v) - m; s += d * d }
        return p.v.isEmpty ? 0 : s / Double(p.v.count)
    }

    /// Best spot of `name`'s pictures in rgb, whose rule box there is b: (x, y, score, scale), or nil.
    static func find(_ name: String, _ rgb: RGBImage, _ b: (Double, Double, Double, Double), exact: Bool)
        -> (Double, Double, Double, Double)? {
        if rgb.isEmpty { return nil }
        let grey = Plane(width: rgb.width, height: rgb.height, v: rgb.gray())
        let e = Labels.edges(grey, 1.0)
        let sums = Sums(e)
        var best: (Double, Double, Double, Double)?
        for pic in picturesOf(name) {
            let (kx, ky) = scale(name, pic, b, exact)
            var mine: (Double, Double, Double, Double)?
            // coarse sizes first, then 0.25% steps around the best (exact sizes: just 1.0)
            let first: [Double] = exact ? [1.0] : SCALES
            for m in first {
                if let got = match(e, grey, sums, pic, kx * m, ky * m), got.0 > (mine?.2 ?? -2) { mine = (got.1, got.2, got.0, m) }
            }
            if !exact, let m0 = mine?.3 {
                for step in stride(from: -0.02, through: 0.0201, by: 0.0025) {
                    let m = min(SCALES.last!, max(SCALES.first!, m0 + step))
                    if let got = match(e, grey, sums, pic, kx * m, ky * m), got.0 > (mine?.2 ?? -2) { mine = (got.1, got.2, got.0, m) }
                }
            }
            if let m = mine, m.2 > (best?.2 ?? -2) { best = m }
        }
        guard let b = best, b.2 >= SURE else { return nil }
        return b
    }

    /// The screen area sight searches for `name` when its rule box is b.
    private static func area(_ name: String, _ b: IBox, _ ch: Double, exact: Bool) -> IBox {
        let r = (exact ? REACH_EXACT : REACH) * ch + 0.5 * Double(min(b.w, b.h))
        let grow = exact ? 1.0 : SCALES.last! + 0.03          // room for the biggest size tried
        var out = (Double(b.l) - r, Double(b.t) - r, Double(b.r) + r, Double(b.b) + r)
        let bb = (Double(b.l), Double(b.t), Double(b.r), Double(b.b))
        for pic in picturesOf(name) {
            var (kx, ky) = scale(name, pic, bb, exact)
            kx *= grow; ky *= grow
            out = (min(out.0, bb.0 - pic.l * kx - r), min(out.1, bb.1 - pic.t * ky - r),
                   max(out.2, bb.2 + (Double(pic.grey.width) - pic.l - pic.w) * kx + r),
                   max(out.3, bb.3 + (Double(pic.grey.height) - pic.t - pic.h) * ky + r))
        }
        return IBox(pyRound(out.0), pyRound(out.1), pyRound(out.2), pyRound(out.3))
    }

    /// Find `name`'s window by sight, once per window size, and keep the spot. True when its spot is known.
    @discardableResult
    static func look(_ name: String) -> Bool {
        guard let by = seenBy(name), let w = Roblox.window() else { return false }
        let c = Roblox.clientRect(w)
        if c.w <= 0 || c.h <= 0 { return false }
        let k = key(c)
        guard let b = Points.ruleBox(by) else { return false }
        if spot(by, c, b) != nil { return true }
        lock.lock()
        if mono() - (tried[k + "|" + by] ?? -RETRY_S) < RETRY_S { lock.unlock(); return false }
        tried[k + "|" + by] = mono()
        lock.unlock()
        let exact = Points.exactSize(w)
        var a = area(by, b, Double(c.h), exact: exact)
        a = IBox(max(a.l, c.x), max(a.t, c.y), min(a.r, c.x + c.w), min(a.b, c.y + c.h))
        let rb = (Double(b.l - a.l), Double(b.t - a.t), Double(b.r - a.l), Double(b.b - a.t))
        guard let first = autoreleasepool(invoking: { find(by, Screen.grab(a), rb, exact: exact) }) else { return false }
        rest(0.1)
        guard let again = autoreleasepool(invoking: { find(by, Screen.grab(a), rb, exact: exact) }),
              max(abs(first.0 - again.0), abs(first.1 - again.1)) <= AGREE else { return false }
        var x = Double(a.l) + again.0, y = Double(a.t) + again.1, m = again.3
        let rx = Double(b.l + b.r) / 2, ry = Double(b.t + b.b) / 2
        if max(abs(x - rx), abs(y - ry)) <= SAME_PX && abs(m - 1) <= 0.02 { (x, y, m) = (rx, ry, 1.0) }   // sight agrees
        let spot = [((x - Double(c.x)) / Double(c.w) * 1e5).rounded() / 1e5, ((y - Double(c.y)) / Double(c.h) * 1e5).rounded() / 1e5,
                    (m * 1000).rounded() / 1000, Double(b.w)]
        lock.lock()
        var s = allSpots()
        s[k, default: [:]][by] = spot
        spots = s
        lock.unlock()
        Settings.save(["seen": s])
        Log.out(String(format: "button_seen name=%@ size=%@ moved=%d,%d scale=%.2f score=%.2f", by, k,
                       pyRound(x - rx), pyRound(y - ry), m, again.2))
        return true
    }
}
