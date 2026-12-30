import Accelerate
import CoreGraphics
import Vision

/// Text reading with Apple's Vision (the Windows version used RapidOCR).
enum OCR {
    struct Line {
        let text: String
        let box: CGRect          // in the picture's pixels, top-left origin
        let confidence: Float
        var top: Double { Double(box.minY) }
        var bottom: Double { Double(box.maxY) }
        var left: Double { Double(box.minX) }
        var right: Double { Double(box.maxX) }
    }

    /// Lines of text, top to bottom. Vision's buffers are let go right after, not when the caller's loop ends.
    static func read(_ img: RGBImage, fast: Bool = false) -> [Line] {
        if img.isEmpty { return [] }
        // the same picture read again (a poll of an unchanged screen) costs a hash, not a Vision read
        var h = Hasher()
        h.combine(img.width); h.combine(img.height); h.combine(fast)
        img.px.withUnsafeBytes { h.combine(bytes: $0) }
        let key = h.finalize()
        cacheLock.lock()
        if let hit = cache[key] {
            order.removeAll { $0 == key }
            order.append(key)
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        let out = autoreleasepool { recognise(img, fast: fast) }
        cacheLock.lock()
        cache[key] = out
        order.append(key)
        if order.count > CACHE_N { cache[order.removeFirst()] = nil }
        cacheLock.unlock()
        return out
    }

    static let CACHE_N = 64                  // reads kept, newest used last
    private static var cache = [Int: [Line]]()
    private static var order = [Int]()
    private static let cacheLock = NSLock()

    private static func recognise(_ img: RGBImage, fast: Bool) -> [Line] {
        guard !img.isEmpty, let cg = img.cgImage() else { return [] }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = fast ? .fast : .accurate
        req.usesLanguageCorrection = false
        req.recognitionLanguages = ["en-US"]
        req.minimumTextHeight = 0
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do { try handler.perform([req]) } catch { return [] }
        let W = Double(img.width), H = Double(img.height)
        var out = [Line]()
        for o in req.results ?? [] {
            guard let c = o.topCandidates(1).first else { continue }
            let b = o.boundingBox
            let rect = CGRect(x: Double(b.minX) * W, y: (1 - Double(b.maxY)) * H, width: Double(b.width) * W,
                              height: Double(b.height) * H)
            out.append(Line(text: Autocorrect.fix(c.string), box: rect, confidence: c.confidence))     // look-alikes put right
        }
        return out.sorted { abs($0.box.midY - $1.box.midY) > min($0.box.height, $1.box.height) / 2
            ? $0.box.midY < $1.box.midY : $0.box.minX < $1.box.minX }
    }

    /// Just the text of each line (merchant.read_lines).
    static func lines(_ img: RGBImage) -> [String] { read(img).map { $0.text } }
}

/// Normalised cross-correlation (cv2.matchTemplate with TM_CCOEFF_NORMED), through Accelerate's FFT.
enum Match {
    private static func log2ceil(_ n: Int) -> Int {
        var k = 0
        while (1 << k) < n { k += 1 }
        return k
    }

    /// The score map: one value per spot the template fits, (W - w + 1) x (H - h + 1).
    static func map(_ image: Plane, _ templ: Plane) -> Plane? {
        let W = image.width, H = image.height, w = templ.width, h = templ.height
        guard w > 0, h > 0, w <= W, h <= H else { return nil }
        let rw = W - w + 1, rh = H - h + 1
        let tmean = Float(templ.mean())
        var t = templ.v
        var tss = 0.0
        for i in 0..<t.count { t[i] -= tmean; tss += Double(t[i] * t[i]) }
        var out = Plane(width: rw, height: rh)
        if tss <= 1e-9 { return out }

        // window sums of the picture, for its mean and spread under the template
        var s1 = [Double](repeating: 0, count: (W + 1) * (H + 1))
        var s2 = s1
        for y in 0..<H {
            var r1 = 0.0, r2 = 0.0
            for x in 0..<W {
                let v = Double(image.v[y * W + x])
                r1 += v; r2 += v * v
                s1[(y + 1) * (W + 1) + x + 1] = s1[y * (W + 1) + x + 1] + r1
                s2[(y + 1) * (W + 1) + x + 1] = s2[y * (W + 1) + x + 1] + r2
            }
        }
        let n = Double(w * h)
        func box(_ s: [Double], _ x: Int, _ y: Int) -> Double {
            s[(y + h) * (W + 1) + x + w] - s[y * (W + 1) + x + w] - s[(y + h) * (W + 1) + x] + s[y * (W + 1) + x]
        }

        var corr = [Float](repeating: 0, count: rw * rh)
        if Double(rw * rh) * n < 3e6 {
            // small: straight sums
            image.v.withUnsafeBufferPointer { ip in
                t.withUnsafeBufferPointer { tp in
                    for y in 0..<rh {
                        for x in 0..<rw {
                            var acc: Float = 0
                            for j in 0..<h {
                                var d: Float = 0
                                vDSP_dotpr(ip.baseAddress! + (y + j) * W + x, 1, tp.baseAddress! + j * w, 1, &d,
                                           vDSP_Length(w))
                                acc += d
                            }
                            corr[y * rw + x] = acc
                        }
                    }
                }
            }
        } else {
            let lx = log2ceil(W), ly = log2ceil(H)
            let N = 1 << lx, M = 1 << ly
            guard let setup = vDSP_create_fftsetup(vDSP_Length(max(lx, ly)), FFTRadix(kFFTRadix2)) else { return nil }
            defer { vDSP_destroy_fftsetup(setup) }
            var ir = [Float](repeating: 0, count: N * M), ii = ir
            var tr = ir, ti = ir
            for y in 0..<H { for x in 0..<W { ir[y * N + x] = image.v[y * W + x] } }
            for y in 0..<h { for x in 0..<w { tr[y * N + x] = t[y * w + x] } }
            func fft(_ re: inout [Float], _ im: inout [Float], _ dir: Int32) {
                re.withUnsafeMutableBufferPointer { rp in
                    im.withUnsafeMutableBufferPointer { ip in
                        var s = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                        vDSP_fft2d_zip(setup, &s, 1, 0, vDSP_Length(lx), vDSP_Length(ly), FFTDirection(dir))
                    }
                }
            }
            fft(&ir, &ii, Int32(kFFTDirection_Forward))
            fft(&tr, &ti, Int32(kFFTDirection_Forward))
            for k in 0..<(N * M) {              // I x conj(T)
                let a = ir[k], b = ii[k], c = tr[k], d = ti[k]
                ir[k] = a * c + b * d
                ii[k] = b * c - a * d
            }
            fft(&ir, &ii, Int32(kFFTDirection_Inverse))
            let scale = 1 / Float(N * M)
            for y in 0..<rh { for x in 0..<rw { corr[y * rw + x] = ir[y * N + x] * scale } }
        }
        let tnorm = tss.squareRoot()
        for y in 0..<rh {
            for x in 0..<rw {
                let a = box(s1, x, y), b = box(s2, x, y)
                let variance = b - a * a / n
                // a plain fill under the template: the score is noise over nothing (cv2 gives NaN there)
                out.v[y * rw + x] = variance > 1e-3 * n ? Float(Double(corr[y * rw + x]) / (tnorm * variance.squareRoot())) : 0
            }
        }
        return out
    }

    /// Best score anywhere, and where (its top-left corner).
    static func best(_ image: Plane, _ templ: Plane) -> (score: Double, x: Int, y: Int) {
        guard let m = map(image, templ), !m.v.isEmpty else { return (-1, 0, 0) }
        var v: Float = 0
        var i: vDSP_Length = 0
        vDSP_maxvi(m.v, 1, &v, &i, vDSP_Length(m.v.count))
        return (Double(v), Int(i) % m.width, Int(i) / m.width)
    }

    /// The score of two same-sized pictures.
    static func same(_ a: Plane, _ b: Plane) -> Double {
        guard a.width == b.width, a.height == b.height, !a.v.isEmpty else { return -1 }
        let ma = a.mean(), mb = b.mean()
        var num = 0.0, da = 0.0, db = 0.0
        for i in 0..<a.v.count {
            let x = Double(a.v[i]) - ma, y = Double(b.v[i]) - mb
            num += x * y; da += x * x; db += y * y
        }
        let d = (da * db).squareRoot()
        return d > 0 ? num / d : (da == db ? 1 : 0)
    }
}
