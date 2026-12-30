import Accelerate
import AVFoundation
import VideoToolbox
import Carbon.HIToolbox
import CoreVideo
import Foundation

/// Writes RGB frames to an H.264 .mp4 (cv2.VideoWriter's job on Windows).
final class VideoWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let width: Int, height: Int
    private let fps: Double
    private var count = 0

    init?(url: URL, width w: Int, height h: Int, fps: Double) {
        width = max(2, w / 2 * 2)
        height = max(2, h / 2 * 2)
        self.fps = max(1, fps)
        try? FileManager.default.removeItem(at: url)
        guard let wr = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        writer = wr
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ img0: RGBImage) {
        let img = img0.width == width && img0.height == height ? img0 : img0.resized(width, height)
        guard let pool = adaptor.pixelBufferPool else { return }
        var pbOut: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
        guard let pb = pbOut else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            var d = vImage_Buffer(data: base, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                  rowBytes: CVPixelBufferGetBytesPerRow(pb))
            img.px.withUnsafeBytes { sp in              // read only; vImage just wants a mutable pointer type
                var s = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: sp.baseAddress), height: vImagePixelCount(height), width: vImagePixelCount(width),
                                      rowBytes: width * 3)
                _ = vImageConvert_RGB888toBGRA8888(&s, nil, 255, &d, false, vImage_Flags(kvImageNoFlags))
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        var waited = 0
        while !input.isReadyForMoreMediaData && waited < 200 { rest(0.01); waited += 1 }
        let t = CMTime(value: CMTimeValue(count) * 1000, timescale: CMTimeScale((fps * 1000).rounded()))
        _ = adaptor.append(pb, withPresentationTime: t)
        count += 1
    }

    func finish() {
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        _ = done.wait(timeout: .now() + 60)
    }
}

/// Auto clip rare auras: keeps recent frames and saves a video when a rare one rolls (clipper.py).
enum Auras {
    static let AURAS_URL = "https://raw.githubusercontent.com/ManasAarohi1/MMacro/main/auras.json"
    static var LIVE: String { Paths.inApp("auras.json") }     // the last list fetched from GitHub
    private static var namesCache: [String: (Int, [String: Int])]?
    private static var tableCache: [String: (Int, [String: Int])]?
    private static let lock = NSLock()

    static func norm(_ name: String?) -> String { Re.sub("[^a-z0-9]", "", (name ?? "").lowercased()) }

    static func biomeKey(_ name: String?) -> String {
        norm(Re.sub("^\\W*the\\s+", "", (name ?? "").trimmed, i: true))
    }

    /// [name: (1 in N, [biome: 1 in M])], bad entries dropped.
    static func parse(_ body: String) -> [String: (Int, [String: Int])] {
        guard let d = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        var out = [String: (Int, [String: Int])]()
        for (k, v) in obj {
            guard let list = v as? [Any], list.count == 2, jsonKind(list[0]) == .number,
                  let n = (list[0] as? NSNumber)?.intValue, let biomes = list[1] as? [String: Any] else { continue }
            var b = [String: Int]()
            var ok = true
            for (bk, bv) in biomes {
                if jsonKind(bv) == .number, let m = (bv as? NSNumber)?.intValue { b[bk] = m } else { ok = false }
            }
            if ok { out[k] = (n, b) }
        }
        return out
    }

    /// The built-in list, with the fetched one on top (it can add and change, never remove).
    private static func load() -> [String: (Int, [String: Int])] {
        var auras = [String: (Int, [String: Int])]()
        auras.merge(parse(AurasData.json)) { $1 }
        if let d = FileManager.default.contents(atPath: LIVE) {
            auras.merge(parse(String(decoding: d, as: UTF8.self))) { $1 }
        }
        return auras
    }

    /// Fetch the aura list from GitHub. Returns how many are known.
    static func refresh(timeout: Double = 10) throws -> Int {
        guard let url = URL(string: AURAS_URL) else { throw MacroError.runtime("bad aura list URL") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("MMacro", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        var body: Data?
        var failure: Error?
        URLSession.shared.dataTask(with: req) { data, _, error in
            body = data
            failure = error
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 5)
        if let e = failure { throw e }
        guard let b = body, !parse(String(decoding: b, as: UTF8.self)).isEmpty else {
            throw MacroError.runtime("not an aura list")
        }
        Paths.ensureAppDir()
        FileManager.default.createFile(atPath: LIVE + ".tmp", contents: b)
        _ = try? FileManager.default.removeItem(atPath: LIVE)
        try FileManager.default.moveItem(atPath: LIVE + ".tmp", toPath: LIVE)
        let n = load()
        lock.lock()
        namesCache = n
        tableCache = nil
        lock.unlock()
        return n.count
    }

    static func names() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        if namesCache == nil { namesCache = load() }
        return Array(namesCache!.keys)
    }

    /// norm(aura) -> (1 in N, [biome: 1 in M]).
    static func table() -> [String: (Int, [String: Int])] {
        _ = names()
        lock.lock()
        defer { lock.unlock() }
        if tableCache == nil {
            var t = [String: (Int, [String: Int])]()
            for (name, v) in namesCache ?? [:] { t[norm(name)] = v }
            tableCache = t
        }
        return tableCache!
    }

    /// 1 in N for this aura in this biome, or nil.
    static func rarity(_ aura: String, _ biome: String = "", _ line: String = "") -> Int? {
        if let m = Re.search("1 in ([\\d,]+)", line), let n = Int((m[1] ?? "").replacingOccurrences(of: ",", with: "")) {
            return n
        }
        guard let e = table()[norm(aura)] else { return nil }
        let (n, biomes) = e
        let b = biomeKey(biome)
        if let m = biomes[b] { return m }
        if b == "glitched", let least = biomes.values.min() { return least }     // Glitched counts as every biome
        return n
    }
}

/// The player's own recorder clip key: parse, capture and press (macOS keys).
enum ClipKeys {
    static let MODS: [String: (CGKeyCode, CGEventFlags)] = [
        "cmd": (CGKeyCode(kVK_Command), .maskCommand), "command": (CGKeyCode(kVK_Command), .maskCommand),
        "ctrl": (CGKeyCode(kVK_Control), .maskControl), "control": (CGKeyCode(kVK_Control), .maskControl),
        "shift": (CGKeyCode(kVK_Shift), .maskShift), "alt": (CGKeyCode(kVK_Option), .maskAlternate),
        "option": (CGKeyCode(kVK_Option), .maskAlternate), "opt": (CGKeyCode(kVK_Option), .maskAlternate),
    ]
    static let NAMED: [String: Int] = [
        "space": kVK_Space, "enter": kVK_Return, "return": kVK_Return, "tab": kVK_Tab, "esc": kVK_Escape,
        "home": kVK_Home, "end": kVK_End, "delete": kVK_ForwardDelete, "del": kVK_ForwardDelete,
        "backspace": kVK_Delete, "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "up": kVK_UpArrow,
        "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow, "help": kVK_Help,
    ]
    static let FKEYS: [Int] = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                               kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    static let NUMPAD: [Int] = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
                                kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
    static let LETTERS: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
    ]

    /// 'Cmd+Shift+5' -> ([modifier keys], key). Throws if it's not a valid combo.
    static func parse(_ text: String) throws -> ([CGKeyCode], CGKeyCode, CGEventFlags) {
        let parts = Re.split("\\s*\\+\\s*", text.trimmed).map { $0.trimmed.lowercased() }.filter { !$0.isEmpty }
        guard let key = parts.last else { throw MacroError.runtime("no key set") }
        let mods = parts.dropLast()
        if mods.contains(where: { MODS[$0] == nil }) {
            throw MacroError.runtime("\(text): only Cmd, Ctrl, Shift and Option go before the key")
        }
        if MODS[key] != nil { throw MacroError.runtime("\(text): needs a key after the modifiers") }
        var code: Int
        if let m = Re.fullmatch("f([1-9]|1[0-9]|20)", key), let n = Int(m[1] ?? "") {
            code = FKEYS[n - 1]
            if n <= 2 { throw MacroError.runtime("\(text): F1 and F2 start and stop MMacro") }
        } else if let m = Re.fullmatch("(?:num|numpad)([0-9])", key), let n = Int(m[1] ?? "") {
            code = NUMPAD[n]
        } else if let n = NAMED[key] {
            code = n
        } else if key.count == 1, let ch = key.first, let n = LETTERS[ch] {
            code = n
        } else if let m = Re.fullmatch("key([0-9a-f]{2})", key), let n = Int(m[1] ?? "", radix: 16) {
            code = n                                 // unnamed key, as keyName writes it
        } else {
            throw MacroError.runtime("\(text): '\(key)' is not a key this knows")
        }
        var seen = Set<String>(), codes = [CGKeyCode](), flags: CGEventFlags = []
        for m in mods {
            guard let pair = MODS[m] else { continue }
            let (c, f) = pair
            if seen.insert("\(c)").inserted { codes.append(c); flags.insert(f) }
        }
        return (codes, CGKeyCode(code), flags)
    }

    static let MOD_CODES: [Int: String] = [kVK_Command: "Cmd", kVK_RightCommand: "Cmd", kVK_Control: "Ctrl",
                                           kVK_RightControl: "Ctrl", kVK_Shift: "Shift", kVK_RightShift: "Shift",
                                           kVK_Option: "Option", kVK_RightOption: "Option"]

    static func keyName(_ code: Int) -> String {
        if let i = FKEYS.firstIndex(of: code) { return "F\(i + 1)" }
        if let i = NUMPAD.firstIndex(of: code) { return "Num\(i)" }
        if let ch = LETTERS.first(where: { $0.value == code })?.key { return String(ch).uppercased() }
        if let n = NAMED.first(where: { $0.value == code && !["del", "return"].contains($0.key) })?.key {
            return n.capitalized
        }
        return String(format: "Key%02X", code)
    }

    /// Held keys as 'Cmd+Shift+S': modifiers, then the last key pressed.
    static func comboText(_ held: [Int]) -> String? {
        let mods = ["Cmd", "Ctrl", "Shift", "Option"].filter { n in held.contains { MOD_CODES[$0] == n } }
        let keys = held.filter { MOD_CODES[$0] == nil }
        guard let last = keys.last else { return nil }
        return (mods as! Array<String> + [keyName(last)]).joined(separator: "+")
    }

    /// Wait for the player's clip key (or combo) and return it as text. nil on timeout or Esc.
    static func capture(timeout: Double = 15.0) -> String? {
        let end = mono() + timeout
        var held = [Int]()
        while mono() < end {
            let now = (0..<128).filter { $0 != kVK_Function && Input.isDown(CGKeyCode($0)) }
            if now.contains(kVK_Escape) { return nil }
            for k in now where !held.contains(k) { held.append(k) }
            if !held.isEmpty && now.isEmpty, let t = comboText(held) { return t }
            if !held.isEmpty && now.isEmpty { held = [] }          // only modifiers, wait for a real key
            rest(0.02)
        }
        return nil
    }

    /// Press and release the combo. Always lets go of everything.
    static func press(_ text: String) throws {
        let (mods, key, flags) = try parse(text)
        Input.lock.lock()                      // keep the macro's own input out of the middle
        defer { Input.lock.unlock() }
        var held = [CGKeyCode]()
        for c in mods {
            Input.send(c, down: true)
            held.append(c)
            rest(0.03)
        }
        Input.send(key, down: true, extra: flags)
        held.append(key)
        rest(0.08)
        for c in held.reversed() {
            Input.send(c, down: false, extra: c == key ? flags : [])
            rest(0.02)
        }
    }
}

/// A rolling buffer of hardware-encoded H.264: the clip recorder's memory, kept to `keep()` seconds and trimmed at
/// keyframes, so a saved clip always starts on one. Saving copies the frames into an .mp4 as they are (no re-encode).
final class VideoRing {
    static let BITRATE = 2_000_000           // 90 s is at most ~22 MB (JPEG frames took 100 MB and more)
    static let KEY_S = 2.0                   // a keyframe this often: what the buffer is trimmed by

    private var session: VTCompressionSession?
    private var size = (0, 0)
    private let lock = NSLock()
    private var samples = [(at: Double, sample: CMSampleBuffer, key: Bool)]()
    private var bytes = 0
    var keep: () -> Double = { Double(Clipper.BEFORE_S) }

    /// Bytes buffered now.
    var buffered: Int { lock.lock(); defer { lock.unlock() }; return bytes }

    private func open(_ w: Int, _ h: Int) -> Bool {
        if let s = session, size == (w, h) { _ = s; return true }
        close()
        var made: VTCompressionSession?
        let spec = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true] as CFDictionary
        let status = VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_H264,
                                                encoderSpecification: spec, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                                outputCallback: nil, refcon: nil, compressionSessionOut: &made)
        guard status == noErr, let s = made else { return false }
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: VideoRing.BITRATE as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: VideoRing.KEY_S as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        VTCompressionSessionPrepareToEncodeFrames(s)
        session = s
        size = (w, h)
        return true
    }

    /// Encode one frame taken at `at` (wall clock); the result lands in the buffer.
    func add(_ pb: CVPixelBuffer, at: Double) {
        guard open(CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb)), let s = session else { return }
        let pts = CMTime(seconds: at, preferredTimescale: 1000)
        VTCompressionSessionEncodeFrame(s, imageBuffer: pb, presentationTimeStamp: pts, duration: .invalid, frameProperties: nil,
                                        infoFlagsOut: nil) { [weak self] status, _, sample in
            guard status == noErr, let sample = sample, let self = self else { return }
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
            let key = !((attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
            let n = CMSampleBufferGetTotalSampleSize(sample)
            self.lock.lock()
            self.samples.append((at, sample, key))
            self.bytes += n
            self.trimLocked(at)
            self.lock.unlock()
        }
    }

    /// Drop whole keyframe groups that ended before the window.
    private func trimLocked(_ now: Double) {
        let cut = now - keep()
        // the newest keyframe at or before the cut: everything before it goes
        guard let k = samples.lastIndex(where: { $0.key && $0.at <= cut }), k > 0 else { return }
        for s in samples[..<k] { bytes -= CMSampleBufferGetTotalSampleSize(s.sample) }
        samples.removeFirst(k)
    }

    func clear() {
        lock.lock()
        samples.removeAll()
        bytes = 0
        lock.unlock()
    }

    func close() {
        if let s = session {
            VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(s)
        }
        session = nil
    }

    /// Write the buffered video to an .mp4 as it is. False if nothing usable was buffered.
    func write(to url: URL) -> Bool {
        if let s = session { VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid) }
        lock.lock()
        var all = samples
        lock.unlock()
        if let k = all.firstIndex(where: { $0.key }) { all.removeFirst(k) } else { return false }     // start on a keyframe
        guard all.count >= 2, let format = CMSampleBufferGetFormatDescription(all[0].sample) else { return false }
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        let start = CMSampleBufferGetPresentationTimeStamp(all[0].sample)
        writer.startSession(atSourceTime: .zero)
        for s in all {
            autoreleasepool {
                // times from the start of the clip
                var timing = CMSampleTimingInfo(duration: .invalid,
                                                presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(s.sample) - start,
                                                decodeTimeStamp: .invalid)
                var moved: CMSampleBuffer?
                CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s.sample, sampleTimingEntryCount: 1,
                                                      sampleTimingArray: &timing, sampleBufferOut: &moved)
                var waited = 0
                while !input.isReadyForMoreMediaData && waited < 200 { rest(0.01); waited += 1 }
                if let m = moved { _ = input.append(m) }
            }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        _ = done.wait(timeout: .now() + 60)
        return writer.status == .completed
    }
}

/// Keeps the last BEFORE_S + AFTER_S seconds of the Roblox window: hardware H.264 for the clip, and one small
/// picture a second for the Discord post.
class Clipper {
    static let FPS = 20
    static let BEFORE_S = 90             // the log only shows the aura after its cutscene
    static let AFTER_S = 30
    static let HEIGHTS: [(String, Int)] = [("768p", 768), ("1080p", 1080), ("1440p", 1440), ("4K", 2160)]
    static let HEIGHT = 768
    static let QUALITY = 0.75
    static let SHOT_S = 5.0              // embed picture is from this long before the log line
    static let SHOT_KEEP_S = SHOT_S + 5  // pictures kept for it
    static let SHOT_HEIGHT = 720         // the embed picture never needs more

    static func height(_ name: String) -> Int? { HEIGHTS.first { $0.0 == name }?.1 }

    let say: (String) -> Void
    let fps: Int
    let height: Int
    let video: VideoRing?                // nil: pictures only (the recorder-key clipper)
    let shotEvery: Double
    var frames = [(Double, Data)]()      // small pictures for the embed
    private var stopFlag = false
    private var thread: Thread?
    var saves = 0
    let lock = NSLock()

    init(say: @escaping (String) -> Void = { Log.out($0) }, fps: Int = Clipper.FPS, height: Int = Clipper.HEIGHT,
         video: Bool = true, shotEvery: Double = 1.0) {
        self.say = say
        self.fps = fps
        self.height = height
        self.video = video ? VideoRing() : nil
        self.shotEvery = shotEvery
        self.video?.keep = { [unowned self] in
            self.lock.lock(); defer { self.lock.unlock() }
            // the AFTER_S part only matters while a clip waits to be saved
            return Double(self.saves > 0 ? Clipper.BEFORE_S + Clipper.AFTER_S : Clipper.BEFORE_S)
        }
    }

    func start() {
        if thread != nil && !(thread?.isFinished ?? true) { return }
        lock.lock(); stopFlag = false; lock.unlock()
        let t = Thread { [weak self] in self?.run() }
        t.name = "mmacro.clipper"
        t.qualityOfService = .utility                 // never ahead of the macro's own looks
        thread = t
        t.start()
    }

    func stop() {
        lock.lock(); stopFlag = true; lock.unlock()
    }

    private var stopping: Bool { lock.lock(); defer { lock.unlock() }; return stopFlag }

    /// game.grab's RGB at most `height` tall, never scaled up.
    static func shrink(_ rgb: RGBImage, _ height: Int) -> RGBImage {
        if rgb.height <= height { return rgb }
        return rgb.resized(pyRound(Double(rgb.width) * Double(height) / Double(rgb.height)) / 2 * 2, height)
    }

    private func run() {
        let gap = 1.0 / Double(video != nil ? fps : max(1, Int(1 / shotEvery)))
        var shotAt = -1e9
        while !stopping {
            let t0 = mono()
            autoreleasepool {
                guard Roblox.window() != nil else { return }
                let box = Game.clientBox(0, 0, 1, 1)
                if let v = video, let pb = ScreenCapture.shared.scaled(box, height: height) { v.add(pb, at: wall()) }
                if mono() - shotAt >= shotEvery, let jpg = Clipper.shrink(Screen.grab(box), Clipper.SHOT_HEIGHT).jpeg(Clipper.QUALITY) {
                    shotAt = mono()
                    let now = wall()
                    lock.lock()
                    frames.append((now, jpg))
                    let cut = frames.firstIndex { $0.0 >= now - Clipper.SHOT_KEEP_S } ?? frames.count
                    if cut > 0 { frames.removeFirst(cut) }
                    lock.unlock()
                }
            }
            rest(max(0, gap - (mono() - t0)))
        }
        drop()
    }

    /// Free the buffers once nothing needs them; they're most of the memory.
    func drop() {
        lock.lock()
        let idle = stopFlag && saves == 0
        if idle { frames.removeAll() }
        lock.unlock()
        if idle {
            video?.clear()
            video?.close()
        }
    }

    /// PNG of the last picture at least SHOT_S before `at`, or nil.
    func shot(_ at: Double) -> Data? {
        lock.lock()
        let older = frames.last(where: { $0.0 <= at - Clipper.SHOT_S }) ?? frames.first
        lock.unlock()
        guard let jpg = older?.1, let img = RGBImage.decode(jpg) else { return nil }
        return img.png()
    }

    /// Save the buffer after AFTER_S more seconds, then done(path or nil).
    func clip(_ label: String, done: @escaping (String?) -> Void) {
        lock.lock(); saves += 1; lock.unlock()
        runInBackground("mmacro.clip") { self.save(label, done) }
    }

    private func save(_ label: String, _ done: (String?) -> Void) {
        rest(Double(Clipper.AFTER_S))
        var path: String?
        if let v = video {
            try? FileManager.default.createDirectory(atPath: Paths.clipDir, withIntermediateDirectories: true)
            let name = Re.sub("[^\\w\\- ]", "", label).trimmed.replacingOccurrences(of: " ", with: "_")
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd_HHmmss"
            let p = (Paths.clipDir as NSString).appendingPathComponent("\(f.string(from: Date()))_\(name.isEmpty ? "aura" : name).mp4")
            if v.write(to: URL(fileURLWithPath: p)) {
                path = p
            } else {
                say("ERROR clip_failed label=\"\(label)\" msg=\"nothing buffered, or the video writer would not start\"")
            }
        }
        lock.lock(); saves -= 1; lock.unlock()
        drop()
        done(path)
    }
}

/// Presses the player's own recorder clip key instead. Only keeps a few pictures for the embed.
final class KeyClipper: Clipper {
    let keys: String

    init(keys: String, say: @escaping (String) -> Void = { Log.out($0) }) throws {
        _ = try ClipKeys.parse(keys)
        self.keys = keys
        super.init(say: say, video: false, shotEvery: 0.5)
    }

    /// done("hotkey") once the key went out, nil if it didn't.
    override func clip(_ label: String, done: @escaping (String?) -> Void) {
        runInBackground("mmacro.clipkey") {
            do {
                try ClipKeys.press(self.keys)
            } catch {
                self.say("clip key \(self.keys) not sent - \(error)")
                done(nil)
                return
            }
            self.say("clip key \(self.keys) pressed")
            done("hotkey")
        }
    }
}
