import Accelerate
import AppKit
import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// Screen grabs. A ScreenCaptureKit stream of the display Roblox is on runs at one pixel per point,
/// so a grab is a copy out of the newest frame (Windows grabbed with BitBlt each time).
/// MMacro's own windows (the notice over Roblox) are left out of the picture.
final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenCapture()

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "mmacro.capture", qos: .userInteractive)
    private var stream: SCStream?
    private var displayID: CGDirectDisplayID = 0
    private var displayFrame = CGRect.zero        // global points, top-left origin
    private var frame: CVPixelBuffer?
    private var frameAt = 0.0
    private var starting = false
    private var lastTry = -1e9
    private var saidNoAccess = false
    private var checkedAt = -1e9
    private var grabbedAt = 0.0                   // last grab: the stream stops after IDLE_S without one

    /// Seconds without a grab before the stream is stopped; the next grab starts it again.
    static let IDLE_S = 15.0
    /// Frames a second: 60 while fishing (the reel reacts within a frame or two), else 30, half the work.
    var fps = 30 {
        didSet { if fps != oldValue { stop() } }        // the next grab starts it at the new rate
    }
    /// Background mode: Roblox's window alone, so it's seen behind your other windows.
    var windowOnly = false {
        didSet { if windowOnly != oldValue { stop() } }
    }
    private var windowID: CGWindowID = 0

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }
    static func ask() { _ = CGRequestScreenCaptureAccess() }

    /// The display holding most of `rect` (global points), else the main one.
    static func display(for rect: CGRect?) -> (CGDirectDisplayID, CGRect) {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        var best = (CGMainDisplayID(), CGDisplayBounds(CGMainDisplayID())), area = -1.0
        for id in ids.prefix(Int(n)) {
            let b = CGDisplayBounds(id)
            let a: Double
            if let r = rect {
                let i = b.intersection(r)
                a = i.isNull ? 0 : Double(i.width * i.height)
            } else {
                a = id == CGMainDisplayID() ? 1 : 0
            }
            if a > area { area = a; best = (id, b) }
        }
        return best
    }

    /// Keep a stream going on the display holding `rect`.
    func ensure(for rect: CGRect?) {
        let now = mono()
        lock.lock()
        let running = stream != nil
        let current = displayID
        let busy = starting
        let recently = now - checkedAt < 2.0
        lock.unlock()
        if running && recently { return }
        lock.lock(); checkedAt = now; lock.unlock()
        if windowOnly {
            guard let w = Roblox.window() else { return }
            lock.lock()
            let (id, size) = (windowID, displayFrame.size)
            if running && id == w.id && size == w.bounds.size { displayFrame = w.bounds }     // moved: just follow it
            lock.unlock()
            if running && id == w.id && size == w.bounds.size { return }
            if busy || now - lastTry < 3.0 { return }
            startWindow(w)
            return
        }
        let (id, bounds) = ScreenCapture.display(for: rect)
        if running && id == current && !busy {
            lock.lock(); displayFrame = bounds; lock.unlock()
            return
        }
        if busy || now - lastTry < 3.0 { return }
        start(id)
    }

    func stop() {
        lock.lock()
        let s = stream
        stream = nil
        frame = nil
        lock.unlock()
        s?.stopCapture { _ in }
    }

    private func start(_ id: CGDirectDisplayID) {
        lock.lock()
        starting = true
        lastTry = mono()
        let old = stream
        stream = nil
        frame = nil
        lock.unlock()
        old?.stopCapture { _ in }
        guard ScreenCapture.allowed else {
            if !saidNoAccess {
                saidNoAccess = true
                Log.note("screen", "Screen Recording is not allowed for MMacro: turn it on in System Settings > "
                         + "Privacy & Security > Screen & System Audio Recording, then reopen MMacro")
            }
            lock.lock(); starting = false; lock.unlock()
            return
        }
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self = self else { return }
            defer { self.lock.lock(); self.starting = false; self.lock.unlock() }
            guard let content = content, let display = content.displays.first(where: { $0.displayID == id })
                    ?? content.displays.first else {
                Log.note("screen", "no display to capture: \(error.map { "\($0)" } ?? "none listed")")
                return
            }
            let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.width = Int(display.width)          // points: one pixel per point
            cfg.height = Int(display.height)
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(self.fps))
            cfg.queueDepth = 3                  // the fewest allowed: each queued frame is a full-display buffer
            cfg.showsCursor = false
            cfg.capturesAudio = false
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            do {
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
            } catch {
                Log.note("screen", "capture output not added: \(error)")
                return
            }
            let bounds = CGDisplayBounds(display.displayID)
            s.startCapture { err in
                if let err = err {
                    Log.note("screen", "capture did not start: \(err)")
                    return
                }
                self.lock.lock()
                self.stream = s
                self.displayID = display.displayID
                self.displayFrame = bounds
                self.lock.unlock()
            }
        }
    }

    /// A stream of Roblox's window alone (covered by other windows or not). Its frame stands in for the display's.
    private func startWindow(_ w: RWindow) {
        lock.lock()
        starting = true
        lastTry = mono()
        let old = stream
        stream = nil
        frame = nil
        lock.unlock()
        old?.stopCapture { _ in }
        guard ScreenCapture.allowed else {
            lock.lock(); starting = false; lock.unlock()
            return
        }
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { [weak self] content, error in
            guard let self = self else { return }
            defer { self.lock.lock(); self.starting = false; self.lock.unlock() }
            guard let win = content?.windows.first(where: { $0.windowID == w.id }) else {
                Log.note("screen", "Roblox's window is not capturable: \(error.map { "\($0)" } ?? "not listed")")
                return
            }
            let filter = SCContentFilter(desktopIndependentWindow: win)
            let cfg = SCStreamConfiguration()
            cfg.width = max(2, Int(w.bounds.width))          // points: one pixel per point, as for the display
            cfg.height = max(2, Int(w.bounds.height))
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(self.fps))
            cfg.queueDepth = 3
            cfg.showsCursor = false
            cfg.capturesAudio = false
            if #available(macOS 14.2, *) { cfg.ignoreShadowsSingleWindow = true }    // the frame is the window, no shadow
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            do {
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
            } catch {
                Log.note("screen", "capture output not added: \(error)")
                return
            }
            s.startCapture { err in
                if let err = err {
                    Log.note("screen", "window capture did not start: \(err)")
                    return
                }
                self.lock.lock()
                self.stream = s
                self.windowID = w.id
                self.displayID = 0
                self.displayFrame = w.bounds
                self.lock.unlock()
                Log.note("screen", "capture what=roblox_window size=\(Int(w.bounds.width))x\(Int(w.bounds.height))")
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw), status == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = mono()
        lock.lock()
        frame = buffer
        frameAt = now
        let idle = now - grabbedAt > ScreenCapture.IDLE_S
        lock.unlock()
        // A full-display 60 fps stream costs CPU and keeps frames alive: drop it while nothing is looking
        if idle { stop() }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.note("screen", "capture stopped: \(error.localizedDescription)")
        lock.lock()
        if self.stream === stream { self.stream = nil; frame = nil }
        lock.unlock()
    }

    /// A screen rectangle (global points) as RGB; dark where nothing was captured.
    func grab(_ box: IBox) -> RGBImage {
        let w = max(1, box.w), h = max(1, box.h)
        var out = RGBImage(width: w, height: h)
        lock.lock(); grabbedAt = mono(); lock.unlock()
        ensure(for: CGRect(x: box.l, y: box.t, width: w, height: h))
        var buffer: CVPixelBuffer?
        var origin = CGRect.zero
        let end = mono() + 1.0
        while true {
            lock.lock()
            buffer = frame
            origin = displayFrame
            lock.unlock()
            if buffer != nil || mono() > end { break }
            rest(0.02)
        }
        guard let pb = buffer else { return out }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return out }
        let bw = CVPixelBufferGetWidth(pb), bh = CVPixelBufferGetHeight(pb)
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        let sx = Double(bw) / max(1, Double(origin.width)), sy = Double(bh) / max(1, Double(origin.height))
        let src = base.assumingMemoryBound(to: UInt8.self)
        let ox = Double(box.l) - Double(origin.minX), oy = Double(box.t) - Double(origin.minY)
        let unit = abs(sx - 1) < 0.001 && abs(sy - 1) < 0.001
        if unit {
            // One pixel per point: convert the visible part in one vImage pass instead of pixel by pixel
            let fx0 = Int(ox), fy0 = Int(oy)
            let x0 = max(0, -fx0), x1 = min(w, bw - fx0)
            let y0 = max(0, -fy0), y1 = min(h, bh - fy0)
            if x0 >= x1 || y0 >= y1 { return out }
            out.px.withUnsafeMutableBytes { dp in
                guard let dbase = dp.baseAddress else { return }
                var s = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: src + (fy0 + y0) * rowBytes + (fx0 + x0) * 4),
                                      height: vImagePixelCount(y1 - y0), width: vImagePixelCount(x1 - x0), rowBytes: rowBytes)
                var d = vImage_Buffer(data: dbase + (y0 * w + x0) * 3,
                                      height: vImagePixelCount(y1 - y0), width: vImagePixelCount(x1 - x0), rowBytes: w * 3)
                _ = vImageConvert_BGRA8888toRGB888(&s, &d, vImage_Flags(kvImageNoFlags))
            }
            return out
        }
        out.px.withUnsafeMutableBufferPointer { dst in
            for y in 0..<h {
                let fy = unit ? Int(oy) + y : Int((oy + Double(y)) * sy)
                if fy < 0 || fy >= bh { continue }
                let row = src + fy * rowBytes
                for x in 0..<w {
                    let fx = unit ? Int(ox) + x : Int((ox + Double(x)) * sx)
                    if fx < 0 || fx >= bw { continue }
                    let p = row + fx * 4              // BGRA
                    let o = (y * w + x) * 3
                    dst[o] = p[2]; dst[o + 1] = p[1]; dst[o + 2] = p[0]
                }
            }
        }
        return out
    }

    private var scalePool: (Int, Int, CVPixelBufferPool)?

    /// The screen box (global points) scaled to `height` (width kept even, never scaled up), as a BGRA buffer for
    /// the video encoder: one vImage pass straight from the capture, no RGB copy. nil with no frame yet.
    func scaled(_ box: IBox, height: Int) -> CVPixelBuffer? {
        lock.lock(); grabbedAt = mono(); lock.unlock()
        ensure(for: CGRect(x: box.l, y: box.t, width: box.w, height: box.h))
        lock.lock()
        let buffer = frame, origin = displayFrame
        lock.unlock()
        guard let pb = buffer, box.w > 1, box.h > 1 else { return nil }
        let bw = CVPixelBufferGetWidth(pb), bh = CVPixelBufferGetHeight(pb)
        let sx = Double(bw) / max(1, Double(origin.width)), sy = Double(bh) / max(1, Double(origin.height))
        // the part of the box on this display, in buffer pixels
        let x0 = max(0, Int((Double(box.l) - Double(origin.minX)) * sx)), y0 = max(0, Int((Double(box.t) - Double(origin.minY)) * sy))
        let x1 = min(bw, Int((Double(box.r) - Double(origin.minX)) * sx)), y1 = min(bh, Int((Double(box.b) - Double(origin.minY)) * sy))
        if x1 - x0 < 2 || y1 - y0 < 2 { return nil }
        let oh = min(height, y1 - y0) / 2 * 2
        let ow = max(2, Int(Double(x1 - x0) * Double(oh) / Double(y1 - y0)) / 2 * 2)
        if scalePool == nil || scalePool!.0 != ow || scalePool!.1 != oh {
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 2] as CFDictionary,
                                    [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: ow,
                                     kCVPixelBufferHeightKey: oh, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pool)
            guard let made = pool else { return nil }
            scalePool = (ow, oh, made)
        }
        var outBuf: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, scalePool!.2, &outBuf)
        guard let out = outBuf else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        CVPixelBufferLockBaseAddress(out, [])
        defer {
            CVPixelBufferUnlockBaseAddress(out, [])
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
        }
        guard let base = CVPixelBufferGetBaseAddress(pb), let dst = CVPixelBufferGetBaseAddress(out) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        var a = vImage_Buffer(data: base + y0 * rowBytes + x0 * 4, height: vImagePixelCount(y1 - y0),
                              width: vImagePixelCount(x1 - x0), rowBytes: rowBytes)
        var b = vImage_Buffer(data: dst, height: vImagePixelCount(oh), width: vImagePixelCount(ow),
                              rowBytes: CVPixelBufferGetBytesPerRow(out))
        let err = vImageScale_ARGB8888(&a, &b, nil, vImage_Flags(kvImageNoFlags))      // channel order is kept
        return err == kvImageNoError ? out : nil
    }

    /// Seconds since the newest frame came in.
    var frameAge: Double {
        lock.lock()
        defer { lock.unlock() }
        return frame == nil ? .infinity : mono() - frameAt
    }
}

enum Screen {
    /// game.grab
    static func grab(_ box: IBox) -> RGBImage { ScreenCapture.shared.grab(box) }

    /// game.screenshot: save the Roblox client to the app folder. Never throws.
    static func screenshot(_ name: String) {
        let img = grab(Game.clientBox(0, 0, 1, 1))
        Paths.ensureAppDir()
        if let png = img.png() { FileManager.default.createFile(atPath: Paths.inApp(name), contents: png) }
    }

    /// The whole Roblox client as PNG bytes.
    static func clientPNG() -> Data? { grab(Game.clientBox(0, 0, 1, 1)).png() }
}
