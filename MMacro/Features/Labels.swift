import Accelerate
import CoreGraphics
import ImageIO

/// Fixed game labels found by their look instead of OCR (labels.py).
/// Each label is a mask (LabelsData), scaled to the label's spot and matched on edges.
/// Every answer is yes, no, or nil (unsure): on nil the caller uses OCR.
enum Labels {
    static let YES = 0.6                 // this good or better: it's there
    static let NO = 0.4                  // below this everywhere: it's not there
    static let MARGIN = 0.1
    static let BIG = 32.0                // bigger text is shrunk to about this first
    static let LOW = 0.62, HIGH = 1.45   // font size / box height
    static let STEP = 1.1
    static let SHARP = 1.0
    static let COVER = 0.5
    static let NEAR = 40.0

    private static var masks = [String: Plane]()
    private static var cache = [String: Plane]()
    private static let lock = NSLock()

    /// The white-on-black mask of a label, 0...1.
    static func mask(_ name: String) -> Plane? {
        lock.lock()
        defer { lock.unlock() }
        if let m = masks[name] { return m }
        guard let parts = LabelsData.LABELS[name], let data = Data(base64Encoded: parts.joined()),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil), let rgb = RGBImage(cgImage: cg) else { return nil }
        var p = Plane(width: rgb.width, height: rgb.height)
        for i in 0..<rgb.count {
            p.v[i] = (0.299 * Float(rgb.px[i * 3]) + 0.587 * Float(rgb.px[i * 3 + 1]) + 0.114 * Float(rgb.px[i * 3 + 2])) / 255
        }
        masks[name] = p
        return p
    }

    // MARK: picture tools (cv2 stand-ins on vImage)

    private static func convolve(_ g: Plane, _ kernel: [Float], _ kw: Int, _ kh: Int) -> Plane {
        var out = Plane(width: g.width, height: g.height)
        var src = g.v
        src.withUnsafeMutableBytes { sp in
            out.v.withUnsafeMutableBytes { dp in
                var s = vImage_Buffer(data: sp.baseAddress, height: vImagePixelCount(g.height),
                                      width: vImagePixelCount(g.width), rowBytes: g.width * 4)
                var d = vImage_Buffer(data: dp.baseAddress, height: vImagePixelCount(g.height),
                                      width: vImagePixelCount(g.width), rowBytes: g.width * 4)
                _ = vImageConvolve_PlanarF(&s, &d, nil, 0, 0, kernel, UInt32(kh), UInt32(kw), 0,
                                           vImage_Flags(kvImageEdgeExtend))
            }
        }
        return out
    }

    private static func gaussian(_ g: Plane, _ sigma: Double) -> Plane {
        let r = max(1, Int((3 * sigma).rounded(.up)))
        var k = [Float]()
        for i in -r...r { k.append(Float(exp(-Double(i * i) / (2 * sigma * sigma)))) }
        let s = k.reduce(0, +)
        k = k.map { $0 / s }
        return convolve(convolve(g, k, k.count, 1), k, 1, k.count)
    }

    /// Edge strength of a grey picture, blurred a little.
    static func edges(_ g: Plane, _ blur: Double) -> Plane {
        let dx = convolve(g, [-1, 0, 1, -2, 0, 2, -1, 0, 1], 3, 3)
        let dy = convolve(g, [-1, -2, -1, 0, 0, 0, 1, 2, 1], 3, 3)
        var m = Plane(width: g.width, height: g.height)
        for i in 0..<m.v.count { m.v[i] = (dx.v[i] * dx.v[i] + dy.v[i] * dy.v[i]).squareRoot() }
        return gaussian(m, blur)
    }

    private static func morph(_ g: Plane, _ kw: Int, _ kh: Int, max isMax: Bool) -> Plane {
        var out = Plane(width: g.width, height: g.height)
        var src = g.v
        src.withUnsafeMutableBytes { sp in
            out.v.withUnsafeMutableBytes { dp in
                var s = vImage_Buffer(data: sp.baseAddress, height: vImagePixelCount(g.height),
                                      width: vImagePixelCount(g.width), rowBytes: g.width * 4)
                var d = vImage_Buffer(data: dp.baseAddress, height: vImagePixelCount(g.height),
                                      width: vImagePixelCount(g.width), rowBytes: g.width * 4)
                if isMax {
                    _ = vImageMax_PlanarF(&s, &d, nil, 0, 0, vImagePixelCount(kh), vImagePixelCount(kw),
                                          vImage_Flags(kvImageNoFlags))
                } else {
                    _ = vImageMin_PlanarF(&s, &d, nil, 0, 0, vImagePixelCount(kh), vImagePixelCount(kw),
                                          vImage_Flags(kvImageNoFlags))
                }
            }
        }
        return out
    }

    private static func opened(_ g: Plane, _ kw: Int, _ kh: Int) -> Plane {
        morph(morph(g, kw | 1, kh | 1, max: false), kw | 1, kh | 1, max: true)
    }

    /// g without straight runs longer than a letter stroke (frame lines, plain areas).
    static func unlined(_ g: Plane, _ wide: Double, _ tall: Double) -> Plane {
        let a = opened(g, max(3, Int(wide)), 1), b = opened(g, 1, max(3, Int(tall)))
        var out = g
        for i in 0..<out.v.count { out.v[i] = max(g.v[i] - max(a.v[i], b.v[i]), 0) }
        return out
    }

    /// The label's mask at font size px, scaled by f, padded by 3.
    static func template(_ name: String, _ px: Double, _ f: Double) -> Plane? {
        let key = "\(name)|\(Int((px * 8).rounded()))|\(Int((f * 200).rounded()))"
        lock.lock()
        if let t = cache[key] { lock.unlock(); return t }
        lock.unlock()
        guard let m = mask(name) else { return nil }
        let k = px / LabelsData.REF
        let t = m.resized(max(2, pyRound(Double(m.width) * k)), max(2, pyRound(Double(m.height) * k))).padded(3).scaled(f)
        lock.lock()
        cache[key] = t
        lock.unlock()
        return t
    }

    /// (width, height) of `name`'s template at font size px.
    static func size(_ name: String, _ px: Double) -> (Double, Double) {
        guard let m = mask(name) else { return (0, 0) }
        return (Double(m.width) * px / LabelsData.REF, Double(m.height) * px / LabelsData.REF)
    }

    /// Font sizes `name` can show at in a box: height in [lo, hi], never wider than the box.
    static func sizes(_ name: String, _ boxW: Double, _ boxH: Double, _ lo: Double = LOW, _ hi: Double = HIGH,
                      extra: Double = 0) -> [Double] {
        var out = Set<Double>(), r = lo
        let adv = LabelsData.ADV[name] ?? 1
        while r <= hi * 1.001 {
            out.insert((min(r * boxH, boxW / (adv + extra)) * 10).rounded() / 10)
            r *= STEP
        }
        return out.sorted()
    }

    /// How much brighter the letters are than the gaps between them.
    private static func contrast(_ g: Plane, _ t: Plane, _ at: (Int, Int)) -> Double {
        var on = 0.0, onN = 0, off = 0.0, offN = 0
        let grow = morph(t, 5, 5, max: true)
        for y in 0..<t.height {
            for x in 0..<t.width {
                let gx = at.0 + x, gy = at.1 + y
                if gx < 0 || gy < 0 || gx >= g.width || gy >= g.height { continue }
                if t[x, y] > 0.5 { on += Double(g[gx, gy]); onN += 1 }
                if grow[x, y] < 0.1 { off += Double(g[gx, gy]); offN += 1 }
            }
        }
        if onN == 0 || offN == 0 { return 0 }
        let a = on / Double(onN), b = off / Double(offN)
        return max(0, a - b) / max(a, 20)
    }

    /// (score, box in img pixels, px) of the best spot for `name`.
    static func find(_ img: RGBImage, _ name: String, _ pxs: [Double], plane: (RGBImage) -> Plane)
        -> (Double, IBox?, Double) {
        var top: (Double, IBox?, Double) = (-1, nil, 0)
        guard !img.isEmpty, let lo = pxs.min(), let hi = pxs.max(), lo > 0 else { return top }
        let f = min(1.0, BIG / lo)
        var g = plane(img).scaled(f)
        g = unlined(g, 0.8 * hi * f + 4, 0.9 * hi * f + 4)
        if g.std() < 1.0 { return top }
        let e = edges(g, 2.0)
        func score(_ px: Double) -> (Double, Int, Int, Plane)? {
            guard let t = template(name, px, f), t.width <= e.width, t.height <= e.height else { return nil }
            let r = Match.best(e, edges(t, 2.0))
            return (r.score, r.x, r.y, t)
        }
        var best: (Double, Int, Int, Plane, Double)?
        for px in pxs {
            if let s = score(px), s.0 > (best?.0 ?? -2) { best = (s.0, s.1, s.2, s.3, px) }
        }
        guard let rough = best else { return top }
        for k in -4...4 where k != 0 {                 // refine in 2% steps
            let px = rough.4 * (1 + 0.02 * Double(k))
            if let s = score(px), s.0 > (best?.0 ?? -2) { best = (s.0, s.1, s.2, s.3, px) }
        }
        guard let b = best else { return top }
        let v = b.0 * min(1.0, contrast(g, b.3, (b.1, b.2)) / COVER)
        let box = IBox(pyInt(Double(b.1) / f), pyInt(Double(b.2) / f), pyInt(Double(b.1 + b.3.width) / f),
                       pyInt(Double(b.2 + b.3.height) / f))
        top = (v, box, b.4)
        return top
    }

    /// A score as sure yes (true), sure no (false) or unsure (nil).
    static func call(_ v: Double) -> Bool? { v >= YES ? true : (v < NO ? false : nil) }

    // MARK: Aura Storage: Equip / Unequip

    /// The brightest channel: any label's text on a dark ground.
    static func bright(_ img: RGBImage) -> Plane {
        var p = Plane(width: img.width, height: img.height)
        for i in 0..<img.count { p.v[i] = Float(max(img.px[i * 3], img.px[i * 3 + 1], img.px[i * 3 + 2])) }
        return p
    }

    /// How green and bright: Equip's text runs from aaff9d to 6bff60.
    static func green(_ img: RGBImage) -> Plane {
        var p = Plane(width: img.width, height: img.height)
        for i in 0..<img.count {
            let r = Float(img.px[i * 3]), g = Float(img.px[i * 3 + 1]), b = Float(img.px[i * 3 + 2])
            p.v[i] = max(0, g - max(r, b)) * (g / 255)
        }
        return p
    }

    /// How red and bright: Unequip's text runs from ffacdf to ff5356.
    static func red(_ img: RGBImage) -> Plane {
        var p = Plane(width: img.width, height: img.height)
        for i in 0..<img.count {
            let r = Float(img.px[i * 3]), g = Float(img.px[i * 3 + 1])
            p.v[i] = max(0, r - g) * (r / 255)
        }
        return p
    }

    /// "equip" or "unequip" from a grab of the Equip button, or nil if unsure.
    static func equipButton(_ rgbIn: RGBImage?) -> String? {
        guard let rgb0 = rgbIn, !rgb0.isEmpty, min(rgb0.width, rgb0.height) >= 6 else { return nil }
        let h = Double(rgb0.height), w = Double(rgb0.width)
        let pad = max(3, rgb0.height / 3)
        let rgb = rgb0.padEdge(pad, pad)
        let q = find(rgb, "Equip", sizes("Equip", w, h, 0.45, 1.3), plane: green).0
        let u = find(rgb, "Unequip", sizes("Unequip", w, h, 0.45, 1.3), plane: red).0
        if u >= YES && q < NO { return "unequip" }
        if q >= YES && u < NO { return "equip" }
        return nil
    }

    // MARK: fishing: the red "Cannot Fish" note

    static let BODY = "You do not have enough inventory space."

    /// true if the crop shows the red "Cannot Fish" note, false if surely not, nil if unsure.
    static func cannotFish(_ cropIn: RGBImage?, _ W: Int, _ H: Int) -> Bool? {
        guard let crop0 = cropIn, !crop0.isEmpty else { return nil }
        let bw = 0.9 * 0.199 * Double(W), bh = 0.03 * Double(H)
        let pad = Int(bh)
        let crop = crop0.padEdge(pad, pad)
        let title = find(crop, "Cannot Fish", sizes("Cannot Fish", bw, bh), plane: red).0
        if call(title) != true { return call(title) }
        let body = find(crop, BODY, sizes(BODY, bw, 14, 0.5, 1.2), plane: red).0
        return body >= YES ? true : nil
    }

    // MARK: Biome Selector

    static let DRIVES: [String: (Int, Int, Int)] = [
        "Radiant Star Drive": (28, 115, 255), "Infernal Flame Drive": (255, 55, 55),
        "Unknown Void Drive": (255, 255, 255), "Corrupt Ruin Drive": (151, 46, 255),
        "Golden Dune Drive": (255, 188, 134), "Chilling Frost Drive": (158, 236, 255),
        "Abyss Curse Drive": (88, 155, 255), "Raging Gale Drive": (138, 255, 189),
        "Angelic Hymn Drive": (255, 206, 128),
    ]
    static let PRIMARY = (13, 36, 89), SECONDARY = (134, 188, 255)

    /// How much of `colour` each pixel holds (255 = all), on the line from `base` to it.
    static func keyed(_ img: RGBImage, _ colour: (Int, Int, Int), _ base: (Double, Double, Double)) -> Plane {
        let v = [Double(colour.0) - base.0, Double(colour.1) - base.1, Double(colour.2) - base.2]
        let vv = v.reduce(0) { $0 + $1 * $1 }
        var p = Plane(width: img.width, height: img.height)
        if vv == 0 { return p }
        for i in 0..<img.count {
            let e = [Double(img.px[i * 3]) - base.0, Double(img.px[i * 3 + 1]) - base.1, Double(img.px[i * 3 + 2]) - base.2]
            let t = min(1, max(0, (e[0] * v[0] + e[1] * v[1] + e[2] * v[2]) / vv))
            let off = max(abs(e[0] - t * v[0]), abs(e[1] - t * v[1]), abs(e[2] - t * v[2]))
            p.v[i] = Float(255 * t * min(1, max(0, 1 - off / NEAR)))
        }
        return p
    }

    /// The Biome Selector's title, found by its look: true if surely up, false if surely not, nil if unsure.
    /// Its text is then read by OCR (Selector.read), which also gives each row's spot.
    static func selectorTitle(_ img: RGBImage, _ W: Int, _ H: Int, picked: String? = nil) -> Bool? {
        if img.isEmpty { return nil }
        let h = min(0.38 * Double(H), 0.38 * Double(W) / 1.75)
        let w = 1.75 * h
        let pxs = sizes("BIOME SELECTOR", 0.95 * w, 0.075 * h)
        var tries: [String?] = []
        if let p = picked, DRIVES[p] != nil { tries.append(p) }
        tries.append(nil)
        tries += DRIVES.keys.sorted().filter { $0 != picked }.map { Optional($0) }
        var seen = -1.0
        for d in tries {
            let colour = d.flatMap { DRIVES[$0] } ?? SECONDARY
            let fill = d.flatMap { DRIVES[$0] }.map { (Double($0.0) * 0.25, Double($0.1) * 0.25, Double($0.2) * 0.25) }
                ?? (Double(PRIMARY.0), Double(PRIMARY.1), Double(PRIMARY.2))
            let v = find(img, "BIOME SELECTOR", pxs, plane: { keyed($0, colour, fill) }).0
            seen = max(seen, v)
            if v >= YES { return true }
        }
        return seen < 0 ? false : nil
    }
}
