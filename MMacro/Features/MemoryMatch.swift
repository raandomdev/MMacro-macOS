import Foundation

/// Memory Match at its stand: open it with E, play every pair from memory, or read how long until it's back (memmatch.py).
enum MemoryMatch {
    static let OPEN_S = 4.0
    static let START_WAIT_S = 2.0        // Start is dead for 1 s; 1 s spare
    static let START_S = 10.0
    static let STILL_S = 1.0             // backs still = curtain gone
    static let FLIP_S = 3.0              // else the click was lost
    static let SETTLE_S = 2.5
    static let SHOWN_S = 0.6             // a turn takes 0.6 s
    static let TURN_S = 8.0
    static let END_S = 10.0
    static let GAME_S = 300.0            // a good game takes ~90 s
    static let TRIES = 3
    static let FLIPS = 5
    static let STEP = 0.15
    static let CARDS = 20
    static let CHANCES = 10              // the board ends after this many pairs
    static let FADE_S = 0.65             // a turned card's white flash fades this long
    static let READ_S = 1.0              // looks until two agree
    static let BLANK_S = 4.0             // ... longer while its picture hasn't loaded (new account)
    static var MISSES: String { Paths.inApp("memory mismatches") }
    static let SIZE = 64
    static let INK = 40
    static let BACK = 0.03               // changed share: still its back
    static let SAME = 0.015              // ... same item and amount
    static let HELD = 0.01               // ... card held still
    static let PICTURE = 0.1             // ... same picture at another size (~0.05)
    static let TINT = 10.0               // middle colour: same item within 6, others 16+
    static let GREEN = 50.0              // green over red and blue = matched
    static let LABEL = 0.79              // the amount sits below this
    static let UNIT: [String: Int] = ["h": 3600, "m": 60, "s": 1]

    /// The rewards it knows, by picture (memory_items, now in the asset catalog as mm_<name>).
    static let REWARDS = ["Blood Pack", "Coins", "Fortune Potion I", "Fortune Potion II", "Fortune Potion III", "Godly Potion (Hades)",
                          "Godly Potion (Poseidon)", "Godly Potion (Zeus)", "Hallow Point", "Haste Potion I",
                          "Haste Potion II", "Haste Potion III", "Heavenly Potion", "Lucky Potion", "Potion of Bound",
                          "Rune of Corruption", "Rune of Dust", "Rune of Everything", "Rune of Frost", "Rune of Galaxy",
                          "Rune of Heaven", "Rune of Hell", "Rune of Nothing", "Rune of Rainstorm", "Rune of Wind",
                          "Speed Potion", "Void Coin"]

    static var lastShot: Data?           // end screen PNG, last game
    static var lastWon = [String]()      // rewards matched, last game ("Lucky Potion x5")
    static var lastSkipped = 0           // cards seen that are on the skip list, last game
    static var lastWhy = ""              // why the last game ended: all, chances, time, halt, turn_failed

    /// A card's colour: one even colour (potions), or that plus its brightest quarter.
    typealias Tint = [(Double, Double, Double)]
    typealias Face = (look: RGBImage, tint: Tint?)

    struct Layout {
        var cards: [IBox]
        var close: IBox
        var start: IBox
        var shut: (Int, Int)
    }

    /// Boxes of the cards, Close and Start, and the warning's X, from the client size.
    static func layout() -> Layout {
        let c = Game.clientBox(0, 0, 1, 1)
        let l = Double(c.l), t = Double(c.t), W = Double(c.w), H = Double(c.h)
        let (mw, mh) = Crafter.fit(0.5 * W, 0.5 * H, 1.4)
        let mx = l + (W - mw) / 2, my = t + (H - mh) / 2
        let gx = mx + 0.245 * mw, gy = my + 0.09 * mh, gw = 0.75 * mw, gh = 0.9 * mh     // 5 x 4 cards
        let cw = 0.199 * gw, ch = 0.25 * gh
        let w = pyRound(0.76 * cw), h = pyRound(0.76 * ch)             // inside the edge, amount included
        var cards = [IBox]()
        for col in 0..<5 {
            for row in 0..<4 {
                let x = pyRound(gx + (Double(col) + 0.12) * cw), y = pyRound(gy + (Double(row) + 0.12) * ch)
                cards.append(IBox(x, y, x + w, y + h))
            }
        }
        let close = IBox(pyRound(mx + 0.35 * mw), pyRound(my + 1.02 * mh), pyRound(mx + 0.65 * mw), pyRound(my + 1.09 * mh))
        let (ww, wh) = Crafter.fit(0.3 * W, 0.3 * H, 3.0)               // the "Start Memory Match?" window
        let wx = l + (W - ww) / 2, wy = t + (H - wh) / 2
        let start = IBox(pyRound(wx + 0.02 * ww), pyRound(wy + 0.8 * wh), pyRound(wx + 0.98 * ww), pyRound(wy + 0.95 * wh))
        return Layout(cards: cards, close: close, start: start,
                      shut: (pyRound(wx + 0.994 * ww - 0.06 * wh), pyRound(wy + 0.06 * wh)))
    }

    static func mid(_ b: IBox) -> (Int, Int) { (floorDiv(b.l + b.r, 2), floorDiv(b.t + b.b, 2)) }

    /// Seconds in 'Available after 05h 12m Left', or nil. OCR reads 0 as O in this font.
    static func waitLeft(_ text: String) -> Int? {
        let t = Re.sub("(?<=\\d)o|o(?=\\d)", "0", text.lowercased())
        let s = Re.all("(\\d+)\\s*([hms])", t).reduce(0) { $0 + (Int($1[1] ?? "") ?? 0) * (UNIT[$1[2] ?? ""] ?? 0) }
        return s > 0 ? s : nil
    }

    private static func like(_ text: String, _ words: String) -> Bool { SequenceMatcher(text, words).ratio() >= 0.7 }

    enum State { case ready, wait(Int?) }

    /// .ready, .wait(seconds left, nil if unread), or nil when the window isn't up.
    static func screen() -> State? {
        let b = layout().start
        let text = Crafter.text((Double(b.l), Double(b.t), Double(b.r), Double(b.b)))
        let s = Selector.squash(text)
        if like(s, "startmemorymatch") { return .ready }
        let head = String(s.prefix(14))
        if like(head, "availableafter") && like(String(s.suffix(5)), "ready") { return .ready }   // timer ran out: still playable
        if like(head, "availableafter") || s.hasSuffix("left") { return .wait(waitLeft(text)) }
        return nil
    }

    // MARK: pictures

    /// 5x5 Gaussian blur (cv2's sigma for that size), edges reflected.
    static func blur(_ img: RGBImage) -> RGBImage {
        let k: [Double] = [0.0625, 0.25, 0.375, 0.25, 0.0625]
        let w = img.width, h = img.height
        if w == 0 || h == 0 { return img }
        func reflect(_ i: Int, _ n: Int) -> Int {
            if n == 1 { return 0 }
            var i = i
            while i < 0 || i >= n { i = i < 0 ? -i : 2 * n - 2 - i }
            return i
        }
        var tmp = [Double](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 {
                    var s = 0.0
                    for j in -2...2 { s += k[j + 2] * Double(img.px[(y * w + reflect(x + j, w)) * 3 + c]) }
                    tmp[(y * w + x) * 3 + c] = s
                }
            }
        }
        var out = RGBImage(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 {
                    var s = 0.0
                    for j in -2...2 { s += k[j + 2] * tmp[(reflect(y + j, h) * w + x) * 3 + c] }
                    out.px[(y * w + x) * 3 + c] = UInt8(min(255, max(0, s.rounded())))
                }
            }
        }
        return out
    }

    /// A card shrunk to SIZE x SIZE and blurred: cards sit at fractions of a pixel.
    static func small(_ img: RGBImage) -> RGBImage { blur(img.resized(SIZE, SIZE)) }

    /// Share of pixels where some colour moved more than INK, over rows y0..<y1 of both (same size).
    static func moved(_ a: RGBImage, _ b: RGBImage) -> Double {
        let n = min(a.count, b.count)
        if n == 0 { return 0 }
        var hit = 0
        a.px.withUnsafeBufferPointer { pa in
            b.px.withUnsafeBufferPointer { pb in
                for i in 0..<n {
                    let o = i * 3
                    if abs(Int(pa[o]) - Int(pb[o])) > INK || abs(Int(pa[o + 1]) - Int(pb[o + 1])) > INK
                        || abs(Int(pa[o + 2]) - Int(pb[o + 2])) > INK { hit += 1 }
                }
            }
        }
        return Double(hit) / Double(n)
    }

    /// Like moved, best of a pixel's slide either way.
    static func off(_ a: RGBImage, _ b: RGBImage) -> Double {
        let w = a.width, h = a.height
        var best = Double.infinity
        for y in -1...1 {
            for x in -1...1 {
                let ca = a.crop(max(0, x), max(0, y), w + min(0, x), h + min(0, y))
                let cb = b.crop(max(0, -x), max(0, -y), w + min(0, -x), h + min(0, -y))
                best = min(best, moved(ca, cb))
            }
        }
        return best
    }

    static func near(_ a: RGBImage, _ b: RGBImage, _ limit: Double) -> Bool {
        let rough = moved(a, b)
        return rough < limit || (rough < 5 * limit && off(a, b) < limit)
    }

    /// Mean difference over every 8th pixel from (4, 4).
    private static func coarse(_ a: RGBImage, _ b: RGBImage) -> Double {
        var s = 0, n = 0
        for y in stride(from: 4, to: min(a.height, b.height), by: 8) {
            for x in stride(from: 4, to: min(a.width, b.width), by: 8) {
                let i = (y * a.width + x) * 3, j = (y * b.width + x) * 3
                for c in 0..<3 { s += abs(Int(a.px[i + c]) - Int(b.px[j + c])); n += 1 }
            }
        }
        return n == 0 ? 0 : Double(s) / Double(n)
    }

    private static func rows(_ img: RGBImage, _ y0: Int, _ y1: Int) -> RGBImage { img.crop(0, y0, img.width, y1) }

    static func same(_ a: RGBImage, _ b: RGBImage) -> Bool {
        if coarse(a, b) > 20 { return false }                         // plainly different
        let cut = Int(Double(SIZE) * LABEL)
        return off(rows(a, 0, cut), rows(b, 0, cut)) < SAME && off(rows(a, cut, SIZE), rows(b, cut, SIZE)) < SAME
    }

    /// Same reward picture, whatever the amount; the top band is left out (the matched cover's corners).
    static func samePicture(_ a: RGBImage, _ b: RGBImage) -> Bool {
        let top = SIZE / 10, cut = Int(Double(SIZE) * LABEL)
        let ca = rows(a, top, cut), cb = rows(b, top, cut)
        return coarse(ca, cb) <= 40 && off(ca, cb) < PICTURE
    }

    /// Middle colour of a card, unblurred: tells apart potions that only differ in tint.
    static func tint(_ raw: RGBImage) -> Tint? {
        if raw.isEmpty { return nil }
        let s = raw.resized(50, 50)
        var px = [(Double, Double, Double)]()
        for y in 21..<31 { for x in 19..<31 { let p = s.rgb(x, y); px.append((Double(p.0), Double(p.1), Double(p.2))) } }
        func median(_ v: [Double]) -> Double {
            let s = v.sorted(), n = s.count
            return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
        }
        let mid = (median(px.map { $0.0 }), median(px.map { $0.1 }), median(px.map { $0.2 }))
        let odd = px.filter { max(abs($0.0 - mid.0), abs($0.1 - mid.1), abs($0.2 - mid.2)) > 30 }.count
        if Double(odd) / Double(px.count) < 0.1 { return [mid] }      // potions: one even colour
        // edges move with the card, so also the brightest quarter
        let bright = px.map { $0.0 + $0.1 + $0.2 }
        let sorted = bright.sorted()
        let pos = 0.75 * Double(sorted.count - 1)                      // numpy's linear percentile
        let lo = Int(pos), frac = pos - Double(lo)
        let p75 = sorted[lo] + (sorted[min(lo + 1, sorted.count - 1)] - sorted[lo]) * frac
        let top = zip(px, bright).filter { $0.1 >= p75 }.map { $0.0 }
        let n = Double(top.count)
        return [mid, (top.reduce(0) { $0 + $1.0 } / n, top.reduce(0) { $0 + $1.1 } / n, top.reduce(0) { $0 + $1.2 } / n)]
    }

    static func sameTint(_ a: Tint?, _ b: Tint?, _ most: Double = TINT) -> Bool {
        guard let a = a, let b = b else { return true }
        let n = a.count == 2 && b.count == 2 ? 2 : 1                   // brightest quarters only when both have edges
        let d = (0..<n).map { k in max(abs(a[k].0 - b[k].0), abs(a[k].1 - b[k].1), abs(a[k].2 - b[k].2)) }
        return d.min()! <= most
    }

    /// The 'x200' under a card, read; nil if unreadable. Small cards need the black edge and the blow-up.
    static func amount(_ raw: RGBImage) -> Int? {
        let h = raw.height
        for (tall, top) in [(40, 0.74), (72, 0.76)] {
            let strip = raw.crop(0, Int(top * Double(h)), raw.width, h)
            if strip.isEmpty { continue }
            var padded = RGBImage(width: strip.width + 16, height: strip.height + 16)
            for y in 0..<strip.height {
                for x in 0..<strip.width {
                    let s = (y * strip.width + x) * 3, o = ((y + 8) * padded.width + x + 8) * 3
                    padded.px[o] = strip.px[s]; padded.px[o + 1] = strip.px[s + 1]; padded.px[o + 2] = strip.px[s + 2]
                }
            }
            let k = Double(tall) / Double(padded.height)
            let img = padded.resized(max(1, Int(Double(padded.width) * k)), tall)
            var text = Crafter.ocr(img).map { $0.text }.joined(separator: " ")
            for (from, to) in [("o", "0"), ("O", "0"), ("l", "1"), ("I", "1")] {
                text = text.replacingOccurrences(of: from, with: to)
            }
            if let m = Re.search("\\d[\\d,]*", text), let v = Int((m[0] ?? "").replacingOccurrences(of: ",", with: "")) {
                return v
            }
        }
        return nil
    }

    // MARK: known rewards

    private static var looks = [String: Face?]()

    static func assetName(_ name: String) -> String { "mm_" + Re.sub("[^A-Za-z0-9]", "_", name) }

    /// (look, tint) of a reward picture, or nil.
    static func lookOf(_ name: String) -> Face? {
        if let known = looks[name] { return known }
        var face: Face?
        if let raw = RGBImage.load(png: assetName(name)) { face = (small(raw), tint(raw)) }
        looks[name] = face
        return face
    }

    /// The known reward whose picture (colour left out) a card is closest to, or nil if none is close.
    static func kind(_ look: RGBImage) -> String? {
        let top = SIZE / 10, cut = Int(Double(SIZE) * LABEL)
        var best: String?, score = PICTURE
        for n in REWARDS {
            guard let k = lookOf(n) else { continue }
            let d = off(rows(look, top, cut), rows(k.look, top, cut))
            if d < score { best = n; score = d }
        }
        return best
    }

    /// Faces whose closest known rewards are clearly different pictures.
    static func apart(_ a: Face, _ b: Face) -> Bool {
        guard let ka = kind(a.look), let kb = kind(b.look), ka != kb,
              let la = lookOf(ka), let lb = lookOf(kb) else { return false }
        let top = SIZE / 10, cut = Int(Double(SIZE) * LABEL)
        return off(rows(la.look, top, cut), rows(lb.look, top, cut)) > PICTURE / 2
    }

    /// Same reward picture and colour, whatever the amount.
    static func sameItem(_ a: Face, _ b: Face) -> Bool { samePicture(a.look, b.look) && sameTint(a.tint, b.tint) }

    /// The one known reward whose picture and colour this card matches, or nil.
    static func name(_ look: RGBImage, _ tint: Tint?) -> String? {
        let hits = REWARDS.filter { n in lookOf(n).map { sameItem($0, (look, tint)) } ?? false }
        return hits.count == 1 ? hits[0] : nil
    }

    /// Save a picture to the mismatch folder, keeping only the newest 30.
    static func keep(_ name: String, _ rgb: RGBImage) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: MISSES, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss_"
        guard let png = rgb.png() else { return }
        fm.createFile(atPath: (MISSES as NSString).appendingPathComponent(f.string(from: Date()) + name), contents: png)
        let all = ((try? fm.contentsOfDirectory(atPath: MISSES)) ?? []).sorted()
        for old in all.dropLast(30) { try? fm.removeItem(atPath: (MISSES as NSString).appendingPathComponent(old)) }
    }

    /// Only the amount shows: the picture hasn't loaded yet (new account). Real pictures ink 2.5%+ of the card.
    static func blank(_ look: RGBImage) -> Bool {
        let pic = rows(look, SIZE / 10, Int(Double(SIZE) * LABEL))
        if pic.isEmpty { return true }
        func median(_ c: Int) -> Int {
            let v = (0..<pic.count).map { Int(pic.px[$0 * 3 + c]) }.sorted()
            return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
        }
        let m = (median(0), median(1), median(2))
        var ink = 0
        for i in 0..<pic.count {
            let (r, g, b) = (Int(pic.px[i * 3]), Int(pic.px[i * 3 + 1]), Int(pic.px[i * 3 + 2]))
            if max(abs(r - m.0), abs(g - m.1), abs(b - m.2)) > INK { ink += 1 }
        }
        return Double(ink) / Double(pic.count) < 0.01
    }

    /// (look, tint) of a face-up card just grabbed, or nil if it's mid-turn, green or changed since `face`.
    static func faceOf(_ raw: RGBImage, _ face: RGBImage) -> Face? {
        let look = small(raw)
        if green(look) || !samePicture(look, face) { return nil }     // green, or moved since read
        var white = 0
        for i in 0..<look.count where min(look.px[i * 3], look.px[i * 3 + 1], look.px[i * 3 + 2]) > 230 { white += 1 }
        if Double(white) / Double(max(1, look.count)) > 0.5 { return nil }   // the white flash of a turn
        return (look, tint(raw))
    }

    /// The matched cover: green over the card's top corners, where no picture reaches.
    static func green(_ look: RGBImage) -> Bool {
        let k = SIZE / 10
        var s = (0.0, 0.0, 0.0), n = 0.0
        for y in 0..<k {
            for x in Array(0..<k) + Array((look.width - k)..<look.width) {
                let p = look.rgb(x, y)
                s.0 += Double(p.0); s.1 += Double(p.1); s.2 += Double(p.2); n += 1
            }
        }
        if n == 0 { return false }
        return s.1 / n - max(s.0 / n, s.2 / n) > GREEN
    }

    static func red(_ img: RGBImage) -> Bool {
        if img.isEmpty { return false }
        var n = 0
        for i in 0..<img.count {
            let r = img.px[i * 3], g = img.px[i * 3 + 1], b = img.px[i * 3 + 2]
            if r > 180 && g < 120 && b < 120 { n += 1 }
        }
        return Double(n) / Double(img.count) > 0.02
    }

    /// Press Close on a Memory Match board left up (red, and it reads Close). True if there was one.
    static func shutBoard() -> Bool {
        let box = layout().close
        let img = Screen.grab(box)
        if !red(img) { return false }
        if !Fuzzy.has(Crafter.ocr(img).map { $0.text }.joined(separator: " "), "close") { return false }
        for _ in 0..<3 {
            let (x, y) = mid(box)
            Input.click(x, y, park: false)
            Game.paced(0.5)
            if !red(Screen.grab(box)) { break }
        }
        return true
    }

    static func grab(_ b: IBox) -> RGBImage { Screen.grab(b) }

    // MARK: one game

    /// One game, played from memory.
    final class Board {
        let halt: () -> Bool
        let say: (String) -> Void
        let skip: [Face]                     // rewards not worth a chance
        let boxes: [IBox]
        let close: IBox
        var back: RGBImage?
        var faces = [Int: RGBImage]()        // card -> face, seen and turned back
        var done = Set<Int>()
        var apartPairs = Set<[Int]>()        // pairs that looked alike but didn't match
        var dead = Set<Int>()                // cards that wouldn't turn
        var memo = [[Int]: Bool]()           // (i, j) -> faces alike
        var retried = false
        var turns = 0                        // each pair uses a chance
        var tints = [Int: Tint]()            // card -> middle colour
        var amounts = [Int: Int]()
        var names = [Int: String]()          // card -> known reward, when only one matches
        var raws = [Int: RGBImage]()         // card -> its last full read, kept for a mismatch
        var missed = false

        init(_ halt: @escaping () -> Bool, _ say: @escaping (String) -> Void, skip: [String]) {
            self.halt = halt
            self.say = say
            self.skip = skip.compactMap { MemoryMatch.lookOf($0) }
            let o = MemoryMatch.layout()
            boxes = o.cards
            close = o.close
        }

        func look(_ i: Int) -> RGBImage { MemoryMatch.small(MemoryMatch.grab(boxes[i])) }

        func down(_ look: RGBImage) -> Bool {
            guard let b = back else { return false }
            return MemoryMatch.near(look, b, MemoryMatch.BACK)
        }

        func wait(_ s: Double = MemoryMatch.STEP) -> Bool {
            Game.paced(s)
            return !halt()
        }

        private func face(_ k: Int) -> Face { (faces[k]!, tints[k]) }

        /// Wait for every card face down and still; the back's look, or nil.
        func ready() -> RGBImage? {
            let end = mono() + MemoryMatch.START_S * Game.LIMIT
            var since: Double?, last: RGBImage?
            while mono() < end && wait(0.5) {
                let all = (0..<MemoryMatch.CARDS).map { look($0) }
                // per-pixel median of every card: the back
                var med = RGBImage(width: MemoryMatch.SIZE, height: MemoryMatch.SIZE)
                var col = [UInt8](repeating: 0, count: all.count)
                for i in 0..<med.px.count {
                    for (k, l) in all.enumerated() { col[k] = i < l.px.count ? l.px[i] : 0 }
                    col.sort()
                    let n = col.count
                    med.px[i] = n % 2 == 1 ? col[n / 2] : UInt8((Int(col[n / 2 - 1]) + Int(col[n / 2])) / 2)
                }
                if all.allSatisfy({ MemoryMatch.near($0, med, MemoryMatch.BACK) }), let l = last,
                   MemoryMatch.moved(med, l) < MemoryMatch.HELD {
                    since = since ?? mono()
                    if mono() - since! >= MemoryMatch.STILL_S {
                        back = med
                        return med
                    }
                } else {
                    since = nil
                }
                last = med
            }
            return nil
        }

        /// Every card face up: all matched, or the chances ran out and the rest turned over.
        func over() -> Bool { !(0..<MemoryMatch.CARDS).contains { down(look($0)) } }

        /// Click a face-down card and read its face once still. nil if it never turned or didn't hold.
        func flip(_ i: Int) -> RGBImage? {
            for go in 0..<MemoryMatch.FLIPS {
                let (x, y) = MemoryMatch.mid(boxes[i])
                Input.click(x, y, park: false)
                let end = mono() + MemoryMatch.FLIP_S * Game.LIMIT
                var turned = true
                while down(look(i)) {
                    if mono() > end || !wait() { turned = false; break }
                }
                if turned {
                    let opened = mono()
                    var f = settle(i)
                    if let s = f, !down(s), let final = read(i, s, opened) { f = final }
                    return f
                }
                if halt() { return nil }
                say("WARN card_no_turn card=\(i + 1) attempt=\(go + 1)/\(MemoryMatch.FLIPS)")
            }
            return nil
        }

        /// Colour, amount and known reward of a face-up card once its white flash has faded: looks 0.1 s apart
        /// until two agree, longer while its picture hasn't loaded. Its final look, or nil.
        func read(_ i: Int, _ faceIn: RGBImage, _ opened: Double? = nil) -> RGBImage? {
            if let o = opened {
                while mono() < o + MemoryMatch.FADE_S {
                    if !wait(0.05) { return nil }
                }
            }
            var face = faceIn
            let start = mono()
            var last: Face?
            var raw = RGBImage(width: 0, height: 0)
            var item: Face?
            while true {
                raw = MemoryMatch.grab(boxes[i])
                let now = MemoryMatch.small(raw)
                if down(now) { return nil }
                item = MemoryMatch.faceOf(raw, face)
                let blank = item.map { MemoryMatch.blank($0.look) } ?? false
                if let it = item, !blank, let l = last, MemoryMatch.sameTint(l.tint, it.tint, MemoryMatch.TINT / 3) { break }
                if mono() > start + (blank ? MemoryMatch.BLANK_S : MemoryMatch.READ_S) || !wait(0.1) { return nil }
                face = now                                   // flash fading or picture loading: compare with this next
                last = blank ? nil : item
            }
            let (look, tint) = item!
            tints[i] = tint
            amounts[i] = MemoryMatch.amount(raw)
            names[i] = MemoryMatch.name(look, tint)
            raws[i] = raw
            return look
        }

        func settle(_ i: Int) -> RGBImage? {
            let start = mono()
            var prev = look(i)
            while mono() < start + MemoryMatch.SETTLE_S * Game.LIMIT && wait(0.1) {
                let now = look(i)
                if down(now) {                               // wrong pair already turning back
                    return mono() - start >= MemoryMatch.SHOWN_S ? prev : nil
                }
                if MemoryMatch.moved(prev, now) < MemoryMatch.HELD { return now }
                prev = now
            }
            return nil
        }

        /// true if a and b matched (they go green), false if they turned back, nil if neither in time.
        func verdict(_ a: Int, _ fa: RGBImage?, _ b: Int, _ fb: RGBImage?) -> Bool? {
            let end = mono() + MemoryMatch.TURN_S * Game.LIMIT
            while mono() < end && wait() {
                let la = look(a), lb = look(b)
                if down(la) && down(lb) { return false }
                // green that wasn't in its picture
                if (MemoryMatch.green(la) && !(fa.map(MemoryMatch.green) ?? false))
                    || (fb != nil && MemoryMatch.green(lb) && !MemoryMatch.green(fb!)) { return true }
            }
            return nil
        }

        /// Same reward: same known item if both are known, same picture and colour, and the same amount
        /// (as numbers if both read, else as pictures). A card whose picture hasn't loaded matches nothing.
        func same(_ fa: RGBImage, _ a: Int, _ fb: RGBImage, _ b: Int) -> Bool {
            if MemoryMatch.blank(fa) || MemoryMatch.blank(fb) { return false }
            if let ka = names[a], let kb = names[b], ka != kb { return false }
            let ta = tints[a], tb = tints[b]
            if MemoryMatch.apart((fa, ta), (fb, tb)) || !MemoryMatch.samePicture(fa, fb) { return false }
            if ta == nil || tb == nil {
                if !MemoryMatch.sameTint(MemoryMatch.tint(fa), MemoryMatch.tint(fb), 1.5 * MemoryMatch.TINT) { return false }
            } else if !MemoryMatch.sameTint(ta, tb) {
                return false
            }
            if let na = amounts[a], let nb = amounts[b] { return na == nb }
            return MemoryMatch.same(fa, fb)
        }

        func twin(_ face: RGBImage, _ skipCard: Int) -> Int? {
            faces.first { k, f in
                k != skipCard && !done.contains(k) && !dead.contains(k) && !apartPairs.contains([k, skipCard])
                    && same(f, k, face, skipCard)
            }?.key
        }

        /// A skipped reward: never paired on purpose, last chance or not.
        func useless(_ face: RGBImage, _ card: Int) -> Bool {
            skip.contains { MemoryMatch.sameItem((face, tints[card]), $0) }
        }

        func shown(_ k: Int) -> String { "card \(k + 1) x\(amounts[k].map { "\($0)" } ?? "?")" }

        func alike(_ i: Int, _ j: Int) -> Bool {
            if let v = memo[[i, j]] { return v }
            let v = !apartPairs.contains([i, j]) && same(faces[i]!, i, faces[j]!, j)
            memo[[i, j]] = v
            return v
        }

        /// One pair. False when there's nothing left to try.
        func turn() -> Bool {
            let known = faces.keys.filter { !done.contains($0) && !dead.contains($0) }.sorted()
            var pairs = [(Int, Int)]()
            for i in known { for j in known where i < j && alike(i, j) && !useless(faces[i]!, i) { pairs.append((i, j)) } }
            // sure ones (both known as the same reward) first, then biggest: a wrong pair can end the game early
            func rank(_ p: (Int, Int)) -> (Int, Int) {
                let known = names[p.0] != nil && names[p.0] == names[p.1]
                return (known ? 1 : 0, amounts[p.0] ?? amounts[p.1] ?? 0)
            }
            let pair = pairs.max { rank($0) < rank($1) }
            let fresh = (0..<MemoryMatch.CARDS).filter { faces[$0] == nil && !done.contains($0) && !dead.contains($0) }
            let a: Int, b: Int
            let fa: RGBImage?, fb: RGBImage?
            if let p = pair {
                a = p.0
                b = p.1
                fa = flip(a)
                if fa == nil {
                    dead.insert(a)
                    return !halt()
                }
                fb = flip(b)
            } else {
                if fresh.isEmpty && known.isEmpty {
                    if dead.isEmpty || retried {
                        say("WARN turn_failed why=no_cards_left dead=\(dead.count)")
                        return false
                    }
                    dead = []                                 // retry cards that wouldn't turn
                    retried = true
                    return true
                }
                a = fresh.first ?? known[0]
                guard let first = flip(a) else {
                    dead.insert(a)
                    return !halt()
                }
                fa = first
                var other = useless(first, a) ? nil : twin(first, a)
                if other == nil {                            // a skipped reward's twin is left alone
                    let rest = fresh.filter { $0 != a }
                    let pool = rest.isEmpty ? known.filter { $0 != a && !same(faces[$0]!, $0, first, a) } : rest
                    other = pool.first ?? twin(first, a)
                    if pool.isEmpty, let o = other { say("pair_skipped_last a=\"\(shown(a))\" b=\"\(shown(o))\"") }
                    if other == nil { other = known.first { $0 != a } }      // only failed look-alikes: play on
                    if other == nil {
                        say("WARN turn_failed why=no_second_card a=\"\(shown(a))\"")
                        return false
                    }
                }
                b = other!
                fb = flip(b)
            }
            turns += 1
            var matched = verdict(a, fa, b, fb)
            if matched == nil {                              // the game may be over
                if over() {
                    say("WARN turn_failed why=all_face_up_unjudged a=\"\(shown(a))\" b=\"\(shown(b))\"")
                    return false
                }
                matched = fa != nil && fb != nil && same(fa!, a, fb!, b)
            }
            if matched == true {
                done.formUnion([a, b])
                let n = amounts[a] ?? amounts[b]
                MemoryMatch.lastWon.append((names[a] ?? names[b] ?? "Unknown item") + (n.map { " x\($0)" } ?? ""))
                say("pair_matched n=\(done.count / 2) a=\"\(shown(a))\" b=\"\(shown(b))\"")
                return true
            }
            for (k, f) in [(a, fa), (b, fb)] {
                guard let f = f else { continue }
                faces[k] = f
                memo = memo.filter { !$0.key.contains(k) }
            }
            if let x = fa, let y = fb, same(x, a, y, b) {
                apartPairs.formUnion([[a, b], [b, a]])       // alike to us, not to the game
                say("WARN pair_mismatch a=\"\(shown(a))\" b=\"\(shown(b))\" known=\"\(names[a] ?? "None")/\(names[b] ?? "None")\"")
                missed = true
                for k in [a, b] {
                    if let r = raws[k] { MemoryMatch.keep("card\(k + 1).png", r) }
                }
            }
            return true
        }

        /// Pairs matched, or nil if the cards never showed.
        func play() -> Int? {
            if ready() == nil { return nil }
            let end = mono() + MemoryMatch.GAME_S * Game.LIMIT
            MemoryMatch.lastWhy = "turns"
            for _ in 0..<(4 * MemoryMatch.CARDS) {
                var why: String? = done.count == MemoryMatch.CARDS ? "all" : halt() ? "halt" : mono() > end ? "time"
                    : turns >= MemoryMatch.CHANCES ? "chances" : nil
                if why == nil && !turn() { why = halt() ? "halt" : "turn_failed" }
                if let w = why {
                    MemoryMatch.lastWhy = w
                    break
                }
            }
            MemoryMatch.lastSkipped = faces.filter { !done.contains($0.key) && useless($0.value, $0.key) }.count
            return done.count / 2
        }

        /// Picture the face-up board, then press Close once it shows. True if it closed.
        func finish() -> Bool {
            let end = mono() + MemoryMatch.END_S * Game.LIMIT
            var shot = false
            while mono() < end && wait() {
                if !MemoryMatch.red(MemoryMatch.grab(close)) { continue }
                if !shot {
                    if !over() && mono() < end - 1 { continue }          // still turning
                    Game.paced(MemoryMatch.SHOWN_S)
                    let board = Game.grabClient()
                    MemoryMatch.lastShot = board.png()
                    if missed { MemoryMatch.keep("board.png", board) }
                    shot = true
                }
                let (x, y) = MemoryMatch.mid(close)
                Input.click(x, y, park: false)
                Game.paced(0.5)
                if !MemoryMatch.red(MemoryMatch.grab(close)) { return true }
            }
            return false
        }
    }

    enum Outcome {
        case played(Int)                 // pairs matched
        case wait(Int?)                  // seconds until it's back, nil if unread
        case failed(String)
    }

    /// At the stand: E and play, avoiding `skip` rewards.
    static func play(_ halt: @escaping () -> Bool, _ say: @escaping (String) -> Void = { Log.out($0) },
                     skip: [String] = []) -> Outcome {
        var got: State?
        for _ in 0..<TRIES {
            Input.tap("e")
            got = Crafter.until({ screen() }, OPEN_S, halt)
            if got != nil || halt() { break }
        }
        if halt() { return .failed("stopped") }
        guard let up = got else { return .failed("the Memory Match window did not open") }
        let o = layout()
        if case .wait(let left) = up {
            Input.click(o.shut.0, o.shut.1, park: false)
            return .wait(left)
        }
        lastShot = nil
        lastWhy = ""
        lastSkipped = 0
        lastWon = []
        let board = Board(halt, say, skip: skip)
        for _ in 0..<TRIES {
            Game.held(START_WAIT_S)
            let (x, y) = mid(o.start)
            Input.click(x, y, park: false)
            let pairs = board.play()
            if halt() { return .failed("stopped") }                  // mid-game: timer read next time
            if let p = pairs {
                if !board.finish() { say("WARN close_missing") }
                return .played(p)
            }
            if case .ready? = screen() { continue }
            break
        }
        Input.click(o.shut.0, o.shut.1, park: false)
        return .failed("Start did not bring up the cards")
    }
}
