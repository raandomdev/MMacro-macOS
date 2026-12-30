import Foundation

/// Eden: spotting it, walking to it, and the contract (eden.py).
enum Eden {
    static let POINTS: [(String, String)] = [("contract", "Eden: Contract button")]
    static let SHOWS = 0.75              // match score for Eden
    static let SIGNED = 0.8              // match score for the contract
    static let SAME = 0.98               // screen this close to the last one isn't searched again
    static let LOOK_EVERY_S = 3.0
    static let SCALES: [Double] = (0..<20).map { 0.5 + Double($0) / 19.0 }    // numpy.linspace(0.5, 1.5, 20)
    static let SETTLE_S = 25.0
    static let TALK_S = 5.0
    static let CONTRACT_S = 50.0
    static let COOLDOWN_S = 60.0
    static let RECORD_S = 60.0
    static let WORK_W = 800.0            // the screen is searched at about this width
    // Portable Crack spawn -> Eden, camera squared by Collection first
    static let PATH: Fishing.Route = [
        (0, "down", "s"), (0.17, "up", "s"), (0.22, "down", "s"), (0.22, "down", "d"), (2.57, "up", "d"),
        (4.37, "up", "s"), (4.42, "down", "d"), (4.87, "up", "d"), (4.92, "down", "d"), (4.92, "down", "w"),
        (7.92, "up", "w"), (8.12, "down", "w"), (9.12, "up", "w"), (9.32, "down", "w"), (10.32, "up", "w"),
        (10.47, "down", "w"), (12.47, "up", "w"), (12.47, "up", "d"), (12.52, "down", "s"), (12.82, "down", "d"),
        (12.97, "up", "d"), (14.02, "down", " "), (14.82, "up", " "), (20.17, "up", "s"),
    ]

    private static func grey(_ img: RGBImage) -> Plane { Plane(width: img.width, height: img.height, v: img.gray()) }

    static func template(_ name: String) -> Plane? { RGBImage.load(png: name).map(grey) }

    static func client() -> Plane { grey(Game.grabClient()) }

    /// Best match of `template` over the scales, searched at about WORK_W wide.
    static func bestScore(_ gray: Plane, _ template: Plane, _ scales: [Double] = SCALES) -> Double {
        if gray.isEmpty || template.isEmpty { return -1 }
        let f = min(1.0, WORK_W / Double(gray.width))
        let g = f < 1 ? gray.scaled(f) : gray
        var best = -1.0
        for scale in scales {
            let k = scale * f
            let w = pyRound(Double(template.width) * k), h = pyRound(Double(template.height) * k)
            if w < 4 || h < 4 || w > g.width || h > g.height { continue }
            best = max(best, Match.best(g, template.resized(w, h)).score)
        }
        return best
    }

    /// Watches for Eden, skipping screens that haven't changed.
    final class Watcher {
        let eden: Plane?
        var last: Plane?
        var looked = -1e9

        init() { eden = Eden.template("eden") }

        func seen() -> Bool {
            if mono() - looked < Eden.LOOK_EVERY_S { return false }
            looked = mono()
            guard let eden = eden else { return false }
            let gray = Eden.client()
            let small = gray.resized(64, 64)
            if let l = last, Match.same(small, l) >= Eden.SAME { return false }
            last = small
            return Eden.bestScore(gray, eden) >= Eden.SHOWS
        }
    }

    static func signed(_ stop: () -> Bool, timeout: Double = CONTRACT_S) -> Bool {
        guard let contract = template("contract") else { return false }
        let end = wall() + timeout
        while wall() < end && !stop() {
            if bestScore(client(), contract, [1.0]) >= SIGNED { return true }
            rest(0.5)
        }
        return false
    }

    /// Drag the camera down 250 px, same as when the path was recorded.
    static func tilt() {
        let b = Game.clientBox(0.5, 0.4, 0.5, 0.4)
        Input.glide(b.l, b.t)
        rest(0.05)
        Input.button("right", true)
        for _ in 0..<5 {
            Input.relative(dx: 0, dy: 50)
            rest(0.01)
        }
        Input.button("right", false)
        rest(0.5)
    }

    static func walk(_ stop: () -> Bool) {
        _ = Fishing.walk(PATH, stop)
        Input.releaseAll()
    }

    /// Record the client to an .mp4 in the app folder. Never throws.
    static func record(_ seconds: Double, _ stop: @escaping () -> Bool) {
        Paths.ensureAppDir()
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        let path = Paths.inApp("eden_\(f.string(from: Date())).mp4")
        let first = Game.grabClient()
        guard !first.isEmpty, let out = VideoWriter(url: URL(fileURLWithPath: path), width: first.width,
                                                     height: first.height, fps: 20) else { return }
        let end = wall() + seconds
        while wall() < end && !stop() {
            let t0 = mono()
            autoreleasepool {
                let frame = Game.grabClient()
                if frame.width == first.width && frame.height == first.height { out.append(frame) }
            }
            rest(max(0, 1.0 / 20.0 - (mono() - t0)))
        }
        out.finish()
        Log.note("eden", "recorded \(path)")
    }
}
