import Accelerate
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// A rectangle in screen points: left, top, right, bottom (right and bottom are exclusive).
struct IBox: Equatable, CustomStringConvertible {
    var l: Int, t: Int, r: Int, b: Int
    init(_ l: Int, _ t: Int, _ r: Int, _ b: Int) { self.l = l; self.t = t; self.r = r; self.b = b }
    var w: Int { r - l }
    var h: Int { b - t }
    var cx: Int { floorDiv(l + r, 2) }
    var cy: Int { floorDiv(t + b, 2) }
    var description: String { "(\(l), \(t), \(r), \(b))" }
}

/// An 8-bit RGB picture, row major, top row first (numpy's (h, w, 3) uint8).
struct RGBImage {
    var width: Int
    var height: Int
    var px: [UInt8]

    init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
        px = [UInt8](repeating: 0, count: self.width * self.height * 3)
    }

    init(width: Int, height: Int, px: [UInt8]) {
        self.width = width
        self.height = height
        self.px = px
    }

    var isEmpty: Bool { width <= 0 || height <= 0 }
    var count: Int { width * height }

    @inline(__always) func r(_ x: Int, _ y: Int) -> Int { Int(px[(y * width + x) * 3]) }
    @inline(__always) func g(_ x: Int, _ y: Int) -> Int { Int(px[(y * width + x) * 3 + 1]) }
    @inline(__always) func b(_ x: Int, _ y: Int) -> Int { Int(px[(y * width + x) * 3 + 2]) }
    @inline(__always) func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let i = (y * width + x) * 3
        return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
    }
    @inline(__always) func mn(_ x: Int, _ y: Int) -> Int {
        let i = (y * width + x) * 3
        return Int(min(px[i], px[i + 1], px[i + 2]))
    }
    @inline(__always) func mx(_ x: Int, _ y: Int) -> Int {
        let i = (y * width + x) * 3
        return Int(max(px[i], px[i + 1], px[i + 2]))
    }

    /// Python slicing [y0:y1, x0:x1], clamped to the picture.
    func crop(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> RGBImage {
        let a = min(max(0, x0), width), c = min(max(a, x1), width)
        let b0 = min(max(0, y0), height), d = min(max(b0, y1), height)
        var out = RGBImage(width: c - a, height: d - b0)
        if out.isEmpty { return out }
        let rowBytes = out.width * 3
        px.withUnsafeBufferPointer { src in
            out.px.withUnsafeMutableBufferPointer { dst in
                for y in 0..<out.height {
                    let s = ((b0 + y) * width + a) * 3
                    let o = y * rowBytes
                    for k in 0..<rowBytes { dst[o + k] = src[s + k] }
                }
            }
        }
        return out
    }

    /// The mean of every channel of every pixel.
    func mean() -> Double {
        if px.isEmpty { return 0 }
        var s = 0
        for v in px { s += Int(v) }
        return Double(s) / Double(px.count)
    }

    /// numpy.pad(..., mode='edge')
    func padEdge(_ py: Int, _ pxw: Int) -> RGBImage {
        if isEmpty { return self }
        var out = RGBImage(width: width + 2 * pxw, height: height + 2 * py)
        for y in 0..<out.height {
            let sy = min(max(0, y - py), height - 1)
            for x in 0..<out.width {
                let sx = min(max(0, x - pxw), width - 1)
                let s = (sy * width + sx) * 3, o = (y * out.width + x) * 3
                out.px[o] = px[s]; out.px[o + 1] = px[s + 1]; out.px[o + 2] = px[s + 2]
            }
        }
        return out
    }

    /// cv2's RGB2GRAY as floats.
    func gray() -> [Float] {
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            out[i] = 0.299 * Float(px[i * 3]) + 0.587 * Float(px[i * 3 + 1]) + 0.114 * Float(px[i * 3 + 2])
        }
        return out
    }

    /// The brightest channel of each pixel, as floats.
    func maxPlane() -> [Float] {
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count { out[i] = Float(max(px[i * 3], px[i * 3 + 1], px[i * 3 + 2])) }
        return out
    }

    /// A copy scaled to w x h with high quality interpolation.
    func resized(_ w: Int, _ h: Int) -> RGBImage {
        let w = max(1, w), h = max(1, h)
        if w == width && h == height { return self }
        return autoreleasepool { scaledCopy(w, h) }       // the CG context and images go as soon as it's done
    }

    private func scaledCopy(_ w: Int, _ h: Int) -> RGBImage {
        guard let cg = cgImage(),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return RGBImage(width: w, height: h)
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = ctx.makeImage(), let out = RGBImage(cgImage: scaled) else { return RGBImage(width: w, height: h) }
        return out
    }

    func scaled(_ f: Double) -> RGBImage {
        resized(max(1, pyRound(Double(width) * f)), max(1, pyRound(Double(height) * f)))
    }

    /// `p` px more on every side, in the edge's own colours.
    func padded(_ p: Int) -> RGBImage {
        if isEmpty || p <= 0 { return self }
        var out = RGBImage(width: width + 2 * p, height: height + 2 * p)
        for y in 0..<out.height {
            let sy = min(max(0, y - p), height - 1)
            for x in 0..<out.width {
                let s = (sy * width + min(max(0, x - p), width - 1)) * 3, d = (y * out.width + x) * 3
                out.px[d] = px[s]; out.px[d + 1] = px[s + 1]; out.px[d + 2] = px[s + 2]
            }
        }
        return out
    }

    /// Wraps the RGB bytes as they are (24 bits per pixel), no RGBA copy.
    func cgImage() -> CGImage? {
        if isEmpty { return nil }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: width * 3,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    init?(cgImage cg: CGImage) {
        let w = cg.width, h = cg.height
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        var out = RGBImage(width: w, height: h)
        out.px.withUnsafeMutableBytes { dp in
            var s = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: ctx.bytesPerRow)
            var d = vImage_Buffer(data: dp.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 3)
            _ = vImageConvert_RGBA8888toRGB888(&s, &d, vImage_Flags(kvImageNoFlags))
        }
        self = out
    }

    static func load(png name: String) -> RGBImage? {
        guard let img = NSImage(named: name),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return RGBImage(cgImage: cg)
    }

    func encoded(_ type: UTType, quality: Double? = nil) -> Data? {
        autoreleasepool { encode(type, quality) }          // ImageIO's buffers go right after
    }

    private func encode(_ type: UTType, _ quality: Double?) -> Data? {
        guard let cg = cgImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if let q = quality { props[kCGImageDestinationLossyCompressionQuality] = q }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    func png() -> Data? { encoded(.png) }
    func jpeg(_ quality: Double) -> Data? { encoded(.jpeg, quality: quality) }

    static func decode(_ data: Data) -> RGBImage? {
        autoreleasepool { decodeNow(data) }
    }

    private static func decodeNow(_ data: Data) -> RGBImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return RGBImage(cgImage: cg)
    }
}

/// A yes/no per pixel picture (numpy bool arrays).
struct Mask {
    var width: Int
    var height: Int
    var v: [Bool]

    init(width: Int, height: Int, v: [Bool]) { self.width = width; self.height = height; self.v = v }

    init(_ img: RGBImage, _ test: (Int, Int, Int) -> Bool) {
        width = img.width
        height = img.height
        v = [Bool](repeating: false, count: img.count)
        for i in 0..<img.count {
            v[i] = test(Int(img.px[i * 3]), Int(img.px[i * 3 + 1]), Int(img.px[i * 3 + 2]))
        }
    }

    @inline(__always) subscript(_ x: Int, _ y: Int) -> Bool { v[y * width + x] }
    var count: Int { width * height }
    var size: Int { count }
    func sum() -> Int { v.reduce(0) { $0 + ($1 ? 1 : 0) } }
    func mean() -> Double { count == 0 ? 0 : Double(sum()) / Double(count) }
    func any() -> Bool { v.contains(true) }

    func crop(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Mask {
        let a = min(max(0, x0), width), c = min(max(a, x1), width)
        let b0 = min(max(0, y0), height), d = min(max(b0, y1), height)
        var out = [Bool]()
        out.reserveCapacity((c - a) * (d - b0))
        for y in b0..<d { for x in a..<c { out.append(v[y * width + x]) } }
        return Mask(width: c - a, height: d - b0, v: out)
    }

    func rowAny(_ y: Int) -> Bool {
        for x in 0..<width where v[y * width + x] { return true }
        return false
    }

    func rowMean(_ y: Int) -> Double {
        if width == 0 { return 0 }
        var n = 0
        for x in 0..<width where v[y * width + x] { n += 1 }
        return Double(n) / Double(width)
    }

    func colAny(_ x: Int, _ y0: Int = 0, _ y1: Int? = nil) -> Bool {
        for y in y0..<(y1 ?? height) where v[y * width + x] { return true }
        return false
    }

    static func & (l: Mask, r: Mask) -> Mask {
        Mask(width: l.width, height: l.height, v: zip(l.v, r.v).map { $0 && $1 })
    }
}

/// game._group: blobs of a mask as (x, y, area) in screen points, biggest first.
func groupBlobs(_ mask: Mask, origin: (Int, Int), rowGap: Int, colGap: Int, minArea: Double)
    -> [(x: Double, y: Double, area: Int)] {
    var out = [(x: Double, y: Double, area: Int)]()
    let rows = (0..<mask.height).filter { mask.rowAny($0) }
    if rows.isEmpty { return out }
    for (r0, r1) in runs(rows, rowGap) {
        let cols = (0..<mask.width).filter { mask.colAny($0, r0, r1 + 1) }
        for (c0, c1) in runs(cols, colGap) {
            var area = 0, sx = 0, sy = 0
            for y in r0...r1 {
                for x in c0...c1 where mask[x, y] {
                    area += 1; sx += x - c0; sy += y - r0
                }
            }
            if Double(area) >= minArea && area > 0 {
                out.append((x: Double(origin.0 + c0) + Double(sx) / Double(area),
                            y: Double(origin.1 + r0) + Double(sy) / Double(area), area: area))
            }
        }
    }
    out.sort { $0.area > $1.area }
    return out
}

/// game.hsv for one pixel: H 0..179, S and V 0..255.
func hsvPixel(_ r: Int, _ g: Int, _ b: Int) -> (h: Double, s: Double, v: Double) {
    let v = max(r, g, b)
    let c = v - min(r, g, b)
    let safe = Double(c == 0 ? 1 : c)
    var h: Double
    if v == r {
        h = 30 * Double(g - b) / safe
    } else if v == g {
        h = 60 + 30 * Double(b - r) / safe
    } else {
        h = 120 + 30 * Double(r - g) / safe
    }
    if c == 0 { h = 0 }
    h = h.truncatingRemainder(dividingBy: 180)
    if h < 0 { h += 180 }
    let s = v == 0 ? 0 : 255 * Double(c) / Double(v)
    return (h, s, Double(v))
}

// MARK: - float planes

/// A grey picture as floats (cv2 float32 mats).
struct Plane {
    var width: Int
    var height: Int
    var v: [Float]

    init(width: Int, height: Int, v: [Float]) { self.width = width; self.height = height; self.v = v }
    init(width: Int, height: Int) { self.init(width: width, height: height, v: [Float](repeating: 0, count: width * height)) }

    var isEmpty: Bool { width <= 0 || height <= 0 }
    @inline(__always) subscript(_ x: Int, _ y: Int) -> Float {
        get { v[y * width + x] }
        set { v[y * width + x] = newValue }
    }

    func mean() -> Double {
        if v.isEmpty { return 0 }
        var m: Float = 0
        vDSP_meanv(v, 1, &m, vDSP_Length(v.count))
        return Double(m)
    }

    func std() -> Double {
        if v.isEmpty { return 0 }
        let m = mean()
        var s = 0.0
        for x in v { let d = Double(x) - m; s += d * d }
        return (s / Double(v.count)).squareRoot()
    }

    func crop(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Plane {
        let a = min(max(0, x0), width), c = min(max(a, x1), width)
        let b0 = min(max(0, y0), height), d = min(max(b0, y1), height)
        var out = [Float]()
        out.reserveCapacity((c - a) * (d - b0))
        for y in b0..<d { out.append(contentsOf: v[(y * width + a)..<(y * width + c)]) }
        return Plane(width: c - a, height: d - b0, v: out)
    }

    /// vImage scaling (area-like when shrinking, smooth when growing).
    func resized(_ w: Int, _ h: Int) -> Plane {
        let w = max(1, w), h = max(1, h)
        if w == width && h == height { return self }
        if isEmpty { return Plane(width: w, height: h) }
        var out = Plane(width: w, height: h)
        var srcV = v
        srcV.withUnsafeMutableBytes { sp in
            out.v.withUnsafeMutableBytes { dp in
                var src = vImage_Buffer(data: sp.baseAddress, height: vImagePixelCount(height),
                                        width: vImagePixelCount(width), rowBytes: width * 4)
                var dst = vImage_Buffer(data: dp.baseAddress, height: vImagePixelCount(h),
                                        width: vImagePixelCount(w), rowBytes: w * 4)
                _ = vImageScale_PlanarF(&src, &dst, nil, vImage_Flags(kvImageHighQualityResampling))
            }
        }
        return out
    }

    func scaled(_ f: Double) -> Plane {
        resized(max(1, pyRound(Double(width) * f)), max(1, pyRound(Double(height) * f)))
    }

    func padded(_ p: Int) -> Plane {
        var out = Plane(width: width + 2 * p, height: height + 2 * p)
        for y in 0..<height { for x in 0..<width { out[x + p, y + p] = self[x, y] } }
        return out
    }
}
