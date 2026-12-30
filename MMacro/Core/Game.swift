import AppKit
import Carbon.HIToolbox

/// Everything that touches Roblox's screens: menus, the Inventory, Play, rejoining and calibrated clicks (game.py).
enum Game {
    // MARK: run state

    static var ABORT = false                 // set by Stop
    static var INTERRUPT: (() -> String)?    // set during a turn: a merchant or pop stops it

    static func stopped() -> Bool { ABORT || !(INTERRUPT?() ?? "").isEmpty }

    static let STEP_DELAY = 0.06
    static let SETTLE_S = 0.3                // let menus settle
    static var PACE = 1.0                    // scales paced waits; the PC speed slider sets it
    static var MOUSE_PACE = 1.0              // scales mouse travel; past Fast only this keeps shrinking
    static var LIMIT = 1.0                   // scales timeouts; never below 1 so a fast setting can't cut them short
    static let WAIT_FLOOR = 0.6              // waits never shrink past this

    static func paced(_ s: Double) { rest(s * PACE) }
    /// A hold that only ever gets longer on slow PCs.
    static func held(_ s: Double) { rest(s * LIMIT) }
    static func setPace(_ base: Double) {
        PACE = max(WAIT_FLOOR, base)
        MOUSE_PACE = base
        LIMIT = max(1.0, PACE)
    }

    /// Reset per-run state on Start.
    static func freshSession() {
        Roblox.resetCache()
        Input.missed = 0
    }

    // MARK: client geometry

    /// A rectangle given as fractions of the Roblox client, in screen points.
    static func clientBox(_ l: Double, _ t: Double, _ r: Double, _ b: Double) -> IBox {
        var cw = 2560, ch = 1440, x0 = 0, y0 = 0
        if let w = Roblox.window() {
            let c = Roblox.clientRect(w)
            x0 = c.x; y0 = c.y; cw = c.w; ch = c.h
        }
        let box = IBox(pyInt(Double(x0) + l * Double(cw)), pyInt(Double(y0) + t * Double(ch)),
                       pyInt(Double(x0) + r * Double(cw)), pyInt(Double(y0) + b * Double(ch)))
        return IBox(box.l, box.t, max(box.l + 1, box.r), max(box.t + 1, box.b))
    }

    static func clientBox(_ f: (Double, Double, Double, Double)) -> IBox { clientBox(f.0, f.1, f.2, f.3) }

    static func areaScale() -> Double {
        let b = clientBox(0, 0, 1, 1)
        return max(0.05, Double(b.w * b.h) / (2560.0 * 1440.0))
    }

    static let INVENTORY_TITLE = (0.46, 0.262, 0.54, 0.29)
    static let INVENTORY_X = (0.7285, 0.2639, 0.7426, 0.2889)
    static let WINDOW_TOP = 0.2556           // window's top edge on a 16:9 client

    /// Part of the Inventory window (fractions of a 16:9 client) in pixels of a w x h client.
    static func windowPart(_ box: (Double, Double, Double, Double), _ w: Int, _ h: Int) -> IBox {
        let y = { (f: Double) in pyInt((Double(h) / 2.0 + (f - 0.5) * Double(w) * 9.0 / 16.0).rounded(.toNearestOrEven)) }
        return IBox(pyRound(box.0 * Double(w)), y(box.1), pyRound(box.2 * Double(w)), y(box.3))
    }

    /// Same, in screen points.
    static func windowBox(_ box: (Double, Double, Double, Double)) -> IBox {
        let c = clientBox(0, 0, 1, 1)
        let p = windowPart(box, c.w, c.h)
        return IBox(c.l + p.l, c.t + p.t, c.l + p.r, c.t + p.b)
    }

    static func grabClient() -> RGBImage { Screen.grab(clientBox(0, 0, 1, 1)) }

    /// Is the Inventory / Aura Storage up? White title and X on something darker, plus the window's top edge.
    static func inventoryOpen(_ rgbIn: RGBImage? = nil) -> Bool {
        let rgb = rgbIn ?? grabClient()
        let h = rgb.height, w = rgb.width
        if rgb.isEmpty { return false }

        func lettering(_ box: (Double, Double, Double, Double)) -> (Double, Double) {
            let p = windowPart(box, w, h)
            let c = rgb.crop(p.l, max(0, p.t), p.r, p.b)
            if c.isEmpty { return (0, 255) }
            var white = 0, restSum = 0.0, restN = 0
            for y in 0..<c.height {
                for x in 0..<c.width {
                    let mn = c.mn(x, y), mx = c.mx(x, y)
                    if mn > 185 && mx - mn < 40 {
                        white += 1
                    } else {
                        let (r, g, b) = c.rgb(x, y)
                        restSum += Double(r + g + b) / 3.0
                        restN += 1
                    }
                }
            }
            return (Double(white) / Double(c.count), restN > 0 ? restSum / Double(restN) : 255)
        }

        let (title, behind) = lettering(INVENTORY_TITLE)
        let (cross, _) = lettering(INVENTORY_X)
        if !(0.06...0.5).contains(title) || behind >= 120 || !(0.02...0.5).contains(cross) { return false }
        let top = windowPart((0, WINDOW_TOP, 0, WINDOW_TOP), w, h).t
        let c0 = pyInt(0.27 * Double(w)), c1 = pyInt(0.73 * Double(w))
        let d = max(2, pyRound(Double(w) / 512.0))
        func g(_ x: Int, _ y: Int) -> Double { let (r, gg, b) = rgb.rgb(x, y); return Double(r + gg + b) / 3.0 }
        var edge = 0.0
        if c1 > c0 {
            for y in (top - 3 * d)...(top + 3 * d) where y >= 0 && y < h - 3 * d {
                var n = 0
                for x in c0..<c1 where g(x, y) - g(x, y + 3 * d) >= 20 { n += 1 }
                edge = max(edge, Double(n) / Double(c1 - c0))
            }
        }
        return edge >= 0.7
    }

    /// Shut the Inventory if it was left open.
    @discardableResult
    static func closeGuis() -> Bool {
        if ABORT || !Roblox.steadyFront() { return false }
        shutBySight()
        return true
    }

    static func shutBySight() { _ = closeInventory() }

    /// Leave the pointer on a dead spot, off the side buttons and windows.
    static func parkPointer() {
        if let at = Points.centre(Roblox.FRONT_CLICK) { Input.glide(at.0, at.1) }
    }

    /// Close the Inventory by its X if it's up, then park the pointer. True if it was up.
    @discardableResult
    static func closeInventory(park: Bool = true) -> Bool {
        sideOpen = nil
        if Roblox.takeForeground() == nil { return false }
        let at = inventoryOpen() ? Points.centre("inventoryInvClose") : nil      // Aura Storage's X is in the same spot
        if let at = at {
            say("inventory_close")
            var shut = false
            for _ in 0..<3 {
                Input.click(at.0, at.1)
                rest(0.5)
                if !inventoryOpen() { shut = true; break }
            }
            if !shut { say("WARN inventory_close_failed tries=3") }
        }
        if park { parkPointer() }                       // off the side button
        return at != nil
    }

    /// The whole Roblox client as PNG, or nil.
    static func shotPNG() -> Data? { Roblox.window() == nil ? nil : grabClient().png() }     // never the desktop

    // MARK: a rolled aura's Equip and Delete

    static let ROLL_KEEP_OFF = (0.30, 0.62, 0.70, 0.92)    // where they sit, and the warning they open
    private static var saidRoll = false
    private static var rollSeen: (at: Double, shown: Bool, words: [String: String]) = (-1, false, [:])
    private static let rollLock = NSRecursiveLock()

    /// A rolled aura waits with its blue Equip and red Delete buttons (rgb: the band under the aura's name). Only
    /// their halves nearest the middle count: an NPC's blue first choice and red Leave sit further out.
    static func rollChoice(_ rgb: RGBImage) -> Bool {
        let w = rgb.width, h = rgb.height
        if w == 0 || h == 0 { return false }
        var blue = 0, red = 0
        for y in 0..<h {
            for x in Int(0.2 * Double(w))..<Int(0.8 * Double(w)) {
                let i = (y * w + x) * 3
                let r = Int(rgb.px[i]), g = Int(rgb.px[i + 1]), b = Int(rgb.px[i + 2])
                if x < w / 2 {
                    if b > 200 && abs(r - 106) < 45 && abs(g - 173) < 45 { blue += 1 }
                } else if r > 200 && abs(g - 90) < 45 && abs(b - 93) < 45 { red += 1 }
            }
        }
        let need = 0.0015 * Double(h * w) / 2
        return Double(blue) > need && Double(red) > need
    }

    /// A rolled aura showed its buttons at the last look.
    static var rollWaiting: Bool { rollSeen.shown }

    /// The words in a box of the window, read once per look.
    private static func rollWords(_ l: Double, _ t: Double, _ r: Double, _ b: Double) -> String {
        let key = "\(l),\(t),\(r),\(b)"
        if let w = rollSeen.words[key] { return w }
        let words = Merchant.readLines(Screen.grab(clientBox(l, t, r, b)).scaled(2)).joined(separator: " ")
        rollSeen.words[key] = words
        rollSeen.at = mono()                       // a slow read mustn't use up the 0.5 s: reel clicks wait on it
        return words
    }

    /// Blue and red show: would a click there reach Equip, Delete or their warning? Not on Fish, nor on a choice of
    /// a character's talk box (it lies over them, and its own blue choice and red Leave look the same).
    private static func rollHit(_ x: Int, _ y: Int) -> Bool {
        let c = clientBox(0, 0, 1, 1)
        if Double(y) < Double(c.t) + 0.81 * Double(c.h) {
            let warning = rollWords(0.38, 0.64, 0.62, 0.80)
            return warning.trimmed.isEmpty || ["sure", "cancel", "delete", "equip"].contains { Fuzzy.has(warning, $0) }
        }
        let row = rollWords(0.25, 0.80, 0.75, 0.90)
        let words = row.split(separator: " ").map(String.init)
        if !(words.contains { Fuzzy.same($0, "leave") } || !Points.talkUp().isEmpty) { return true }
        let fx = Double(x - c.l) / Double(max(1, c.w))  // both up at once: keep off the two buttons' own words
        return Fuzzy.has(row, "delete") && min(abs(fx - 0.4), abs(fx - 0.6)) < 0.05
    }

    /// The pointer is on a rolled aura's Equip/Delete (or the warning they open): a click there could swap or
    /// delete an aura, so no click goes there.
    static func rollInWay() -> Bool {
        if Roblox.window() == nil { return false }
        rollLock.lock()
        defer { rollLock.unlock() }
        let k = clientBox(ROLL_KEEP_OFF)
        let (x, y) = Input.cursor()
        if !(k.l <= x && x < k.r && k.t <= y && y < k.b) { return false }
        let now = mono()
        if now - rollSeen.at > 0.5 {                // look at most every 0.5 s, so fast reel clicks aren't slowed
            rollSeen = (now, rollChoice(Screen.grab(clientBox(0.30, 0.80, 0.70, 0.90))), [:])
        }
        if !rollSeen.shown {
            saidRoll = false
            return false
        }
        if !rollHit(x, y) { return false }
        if !saidRoll {
            saidRoll = true
            say("WARN click_refused reason=\"a rolled aura waits for Equip or Delete: pick one yourself\"")
        }
        return true
    }

    /// The middle of the client is all black (a teleport or respawn).
    static func blackedOut() -> Bool {
        let img = Screen.grab(clientBox(0.25, 0.25, 0.75, 0.75))
        if img.isEmpty { return true }
        for y in stride(from: 0, to: img.height, by: 4) {
            for x in stride(from: 0, to: img.width, by: 4) where img.mx(x, y) >= 30 { return false }
        }
        return true
    }

    // MARK: links

    /// The first web address in the text. It ends at a backslash or quote: a browser reads those another way.
    static func webLink(_ text: String) -> String { Re.search("https?://[^\\s\\\\\"]+", text)?.whole ?? "" }

    /// Cut a pasted link's code where it stops ('...136155Roblox' has a word stuck on).
    static func tidyLink(_ text: String) -> String {
        let t = Re.sub("(privateServerLinkCode=\\d+)[^\\d&#\\s]+", "$1", text.trimmed, i: true)
        return Re.sub("(code=[a-fA-F0-9]{32})[^&#\\s]+", "$1", t, i: true)
    }

    /// roblox:// link for a game or private server URL, or nil. A private link never falls back to public.
    static func deeplink(_ text: String) -> String? {
        let web = webLink(text)
        guard !web.isEmpty, let parts = URLComponents(string: web) else { return nil }
        if Re.fullmatch("([a-z0-9-]+\\.)*roblox\\.com", (parts.host ?? "").lowercased()) == nil { return nil }
        var query = [String: String]()
        for item in parts.queryItems ?? [] where query[item.name.lowercased()] == nil {
            query[item.name.lowercased()] = item.value ?? ""
        }
        let path = parts.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        if let first = path.first, ["share", "share-links", "share_links"].contains(first.lowercased()) {
            let code = query["code"] ?? ""
            if Re.fullmatch("[a-fA-F0-9]{32}", code) != nil && (query["type"] ?? "").lowercased() == "server" {
                return "roblox://navigation/share_links?code=\(code)&type=Server"
            }
            return nil
        }
        for (i, seg) in path.prefix(2).enumerated() {
            if ["games", "game-places"].contains(seg.lowercased()) && i + 1 < path.count && path[i + 1].isDecimalNumber {
                guard let code = query["privateserverlinkcode"] else { return "roblox://placeId=\(path[i + 1])" }
                return Re.fullmatch("[A-Za-z0-9]+", code) != nil ? "roblox://placeId=\(path[i + 1])&linkCode=\(code)" : nil
            }
        }
        return nil
    }

    // MARK: staying connected

    static let JOIN_S = 150.0
    static let JOIN_SLOW_S = 300.0           // later tries: a slow PC or server gets longer
    static let START_S = 60.0                // no Roblox process by now: the launch failed
    static let READY_S = 90.0
    static let JOIN_SETTLE_S = 8.0
    static let LOAD_S = 300.0                // from launch: slow PCs show Play 2-3 min after joining
    static let PLAY_POINT: [(String, String)] = [("play", "Play button on the title screen")]
    static let PLAY_PRESSES = 2              // Play clicks before we assume the game started
    static let PLAY_SETTLE_S = 5.0
    static var SKIP_LOADING = true           // click through the loading screen (Play when it's the menu)
    static let SKIP_S = 90.0
    static let SKIP_EVERY_S = 0.5
    static let PLAY_RETRY_S = 8.0
    private static var skipped = 0.0, playTried = 0.0

    /// Click through a loading screen (its middle), or the Play spot on the title screen. True if it clicked.
    @discardableResult
    static func skipLoading(_ watch: Watch, since: Double) -> Bool {
        let now = mono()
        if !SKIP_LOADING || inGame(watch) || now - since > SKIP_S || now - skipped < SKIP_EVERY_S { return false }
        if watch.inMenu {
            if now - playTried < PLAY_RETRY_S || findPlay() != nil { return false }
            playTried = now
            skipped = now
            return pressPoint("play", settle: 0.2)
        }
        if Roblox.findWindow() == nil { return false }
        let c = clientBox(0, 0, 1, 1)
        skipped = now
        Input.click(c.cx, c.cy, park: false, settle: 0, travel: 0)
        return true
    }
    static let PLAY_AFTER_S = 45.0           // press Play this long after opening the server
    static let CLOSED_SETTLE_S = 2.0
    static let PLAY_BOX = (0.0, 0.72, 0.4, 1.0)      // Play sits bottom left
    static let PLAY_RGBS = [(0x7e, 0xff, 0x91), (0x5e, 0x7b, 0xfb)]     // the two Play button colours
    static let PLAY_TOL = 30.0                        // drift of the other two channels
    static let PLAY_MIN = 0.8                         // dimmest Play, of full brightness
    static let REJOIN_GRACE_S = 30.0         // give the game's own rejoin this long first
    static let MENU_S = 90.0                 // trust the title-screen flag this long

    /// Pixels of Play's colour `ref`, down to PLAY_MIN brightness.
    static func playMask(_ rgb: RGBImage, _ ref: (Int, Int, Int) = PLAY_RGBS[0]) -> Mask {
        let c = [Double(ref.0), Double(ref.1), Double(ref.2)]
        let i = c.firstIndex(of: c.max()!)!
        return Mask(rgb) { r, g, b in
            let p = [Double(r), Double(g), Double(b)], k = p[i] / c[i]
            return k >= PLAY_MIN && (0..<3).allSatisfy { $0 == i || abs(p[$0] - c[$0] * k) <= PLAY_TOL }
        }
    }

    /// Play button centre on the title screen, or nil. Green grass above the button does not count.
    static func findPlay() -> (Int, Int)? {
        guard let button = Points.box("loadingPlayButton") else { return nil }
        let box = clientBox(PLAY_BOX)
        let rgb = Screen.grab(box)
        for ref in PLAY_RGBS {
            if let at = playAt(playMask(rgb, ref), box, button) { return at }
        }
        return nil
    }

    private static func playAt(_ mask: Mask, _ box: IBox, _ button: IBox) -> (Int, Int)? {
        let found = groupBlobs(mask, origin: (box.l, box.t), rowGap: 8, colGap: 40, minArea: max(20, 150 * areaScale()))
        guard let top = found.first else { return nil }
        let (x, y, area) = (top.x, top.y, top.area)
        let l = Double(button.l), t = Double(button.t), r = Double(button.r), b = Double(button.b)
        let h = b - t
        if !(l - h <= x && x <= r + h && t - h / 2 <= y && y <= b + h / 2) || Double(area) > 1.3 * (r - l) * h { return nil }
        let hi = button.h
        let inside = mask.crop(max(0, button.l - box.l), max(0, button.t - box.t), max(0, button.r - box.l),
                               max(0, button.b - box.t))
        let above = mask.crop(max(0, button.l - box.l), max(0, button.t - 3 * hi - box.t), max(0, button.r - box.l),
                              max(0, button.t - floorDiv(hi, 2) - box.t))
        if inside.size == 0 || (above.size > 0 && above.mean() * 3 > inside.mean()) { return nil }
        return (Int(x), Int(y))
    }

    /// In game with a real aura? (_None_ shows on the title screen too.)
    static func inGame(_ watch: Watch) -> Bool {
        let onMenu = watch.inMenu && wall() - watch.menuAt < MENU_S
        return watch.aura != nil && watch.aura != "_None_" && !onMenu
    }

    /// Press Play once `due` passes, unless already in game. Returns (next due or nil, pressed).
    static func calibratedPlay(_ watch: Watch, _ due: Double?, _ tell: (String) -> Void) -> (Double?, Bool) {
        guard let due = due, mono() >= due else { return (due, false) }
        if !inGame(watch) {
            tell("pressing Play (\(loadPoints()["play"] != nil ? "Set Play" : "built-in spot"))")
            return (nil, pressPoint("play", settle: 1.0))
        }
        return (nil, false)
    }

    /// Click Play while it's up, at most PLAY_PRESSES times. True once the game started.
    static func pressPlay(_ watch: Watch, stop: () -> Bool = { false }, tell: (String) -> Void = { _ in },
                          timeout: Double = 90.0, playDue: Double? = nil, presses startPresses: Int = 0) -> Bool {
        let end = mono() + timeout, start = mono()
        var gone = 0, saved = false, due = playDue, presses = startPresses
        while mono() < end && !stop() {
            watch.poll()
            let (next, pressed) = calibratedPlay(watch, due, tell)
            due = next
            presses += pressed ? 1 : 0
            let at = presses < PLAY_PRESSES ? findPlay() : nil
            if let at = at {
                gone = 0
                tell("pressing Play")
                Input.click(at.0, at.1)
                presses += 1
                let settle = mono() + PLAY_SETTLE_S
                var misses = 0
                while misses < 2 && mono() < settle {       // gone twice in a row: a pressed look can blink it
                    rest(0.5)
                    misses = findPlay() == nil ? misses + 1 : 0
                }
                if misses >= 2 || findPlay() == nil { return true }
                continue
            } else {
                gone += 1
                if inGame(watch) || (watch.aura != nil && !watch.inMenu && gone >= 3) { return true }
                if watch.inMenu && !saved {
                    saved = true
                    Screen.screenshot("title_screen.png")
                }
            }
            if presses >= PLAY_PRESSES && !(SKIP_LOADING && !inGame(watch)) {
                tell("WARN play_assumed_started presses=\(presses)")
                return true
            }
            let wait = mono() + 3.0
            while mono() < wait && !stop() {
                skipLoading(watch, since: start)
                rest(0.1)
            }
        }
        return inGame(watch)
    }

    static let TAB_WAIT_S = 6.0
    static let MORE_TABS = 10

    /// The browser window showing our page, or nil. Tabs share a title, so the front window goes first.
    static func openedTab(_ before: [CGWindowID: (pid_t, String)], wait: Double = TAB_WAIT_S) -> CGWindowID? {
        let end = mono() + wait
        while mono() < end {
            let wins = Roblox.browserWindows()
            let front = Roblox.frontPID()
            if let id = Roblox.frontWindowID(of: front), let w = wins[id], w.1.lowercased().contains("roblox") {
                return id
            }
            rest(0.25)
        }
        for (id, w) in Roblox.browserWindows() where w.1.lowercased().contains("roblox") && before[id]?.1 != w.1 {
            return id
        }
        return nil
    }

    /// Cmd+W our page and any copies of it behind it. Returns how many tabs closed.
    static func closeTab(_ id: CGWindowID?) -> Int {
        guard let id = id, let entry = Roblox.browserWindows()[id] else { return 0 }
        let pid = entry.0
        if !Roblox.activate(pid: pid) { return 0 }
        rest(0.3)
        var closed = 0
        var page: String?
        for _ in 0..<(1 + MORE_TABS) {
            guard let title = Roblox.windowTitle(id) else { break }
            if Roblox.frontPID() != pid || !title.lowercased().contains("roblox") || (page != nil && title != page) { break }
            page = title
            Input.send(CGKeyCode(kVK_Command), down: true)
            Input.send(CGKeyCode(kVK_ANSI_W), down: true, extra: .maskCommand, text: "w")
            Input.send(CGKeyCode(kVK_ANSI_W), down: false, extra: .maskCommand, text: "w")
            Input.send(CGKeyCode(kVK_Command), down: false)
            closed += 1
            rest(0.4)
            if Roblox.windowTitle(id) == nil { break }          // last tab, window gone
        }
        return closed
    }

    static func closeOpenedTab(_ id: CGWindowID?, _ tell: (String) -> Void) {
        let n = closeTab(id)
        if n > 0 {
            tell("closed \(n) browser tab\(plural(n))")
            Roblox.takeForeground(tries: 2)
        }
    }

    /// True once the game rejoined by itself.
    static func cameBack(_ logDir: String?, _ stop: () -> Bool, _ wait: Double) -> Bool {
        let end = mono() + wait
        while mono() < end && !stop() {
            let watch = Watch(logDir: logDir)
            watch.poll()
            if watch.state == "joined" && inGame(watch) { return true }
            rest(3.0)
        }
        return false
    }

    /// Open roblox:// links with Roblox, anything else the normal Mac way.
    static func openLink(_ target: String, _ tell: (String) -> Void) {
        guard let url = URL(string: target) else { tell("not a link: \(target)"); return }
        let ok = onMain { NSWorkspace.shared.open(url) }
        if !ok { tell("macOS would not open the link") }
    }

    /// Reopen the private server and wait till in game. True if in.
    /// A running Roblox is closed first: at once if `frozen`, else after its own rejoin had a go.
    static func rejoin(_ link: String, tell: @escaping (String) -> Void = { _ in }, stop: @escaping () -> Bool = { false },
                       logDir: String? = nil, browser: Bool = false, frozen: Bool = false, joinS: Double = JOIN_S) -> Bool {
        guard var target = deeplink(link) else {
            tell("the private server link is not a Roblox link")
            return false
        }
        if browser { target = webLink(link) }              // the address that was checked, never the text around it
        let dir = logDir ?? RobloxLog.LOG_DIR
        if frozen {
            tell("closing Roblox (frozen, or the last try failed)")
            if !Roblox.close() { tell("Roblox would not fully close"); return false }
            rest(CLOSED_SETTLE_S)
        } else if Roblox.running() {
            tell("waiting for the game to rejoin by itself")
            if cameBack(dir, stop, REJOIN_GRACE_S) {
                tell("the game rejoined by itself")
                return true
            }
        }
        if Roblox.running() {
            // a second client next to a stuck one joins nothing
            tell("closing Roblox before opening the server again")
            if !Roblox.close() { tell("Roblox would not fully close"); return false }
            rest(CLOSED_SETTLE_S)
        }
        let watch = Watch(logDir: dir)
        watch.poll()            // skip history; only lines after the launch count
        watch.state = nil; watch.why = ""; watch.aura = nil; watch.inMenu = false
        if stop() { return false }
        let web = target.hasPrefix("http")
        let tabs = browser && web ? Roblox.browserWindows() : nil
        tell("rejoin_start browser=\(web) join_wait_s=\(Int(joinS))")
        openLink(target, tell)
        var tab: CGWindowID? = tabs.map { openedTab($0) } ?? nil
        defer { closeOpenedTab(tab, tell) }                 // even if it never joined
        return join(watch, stop, tell, &tab, joinS)
    }

    /// Is one of our Roblox clients running (launched, even with no window yet)?
    static func robloxStarting() -> Bool { !Roblox.processes().isEmpty }

    /// After launch: wait for the join, close the tab, press Play if needed.
    private static func join(_ watch: Watch, _ stop: () -> Bool, _ tell: (String) -> Void, _ tab: inout CGWindowID?,
                             _ joinS: Double = JOIN_S) -> Bool {
        let t0 = mono()
        var joinedAt: Double?
        var started = false
        var playDue: Double? = t0 + PLAY_AFTER_S
        var presses = 0
        while !stop() {
            watch.poll()
            let now = mono()
            let (next, pressed) = calibratedPlay(watch, playDue, tell)
            playDue = next
            presses += pressed ? 1 : 0
            // Roblox logs leaveUGCGameInternal during the handover, before the join
            if watch.state == "lost" && (joinedAt != nil || !watch.why.contains("leaveUGCGameInternal")) {
                tell("the new session was dropped too (\(watch.why))")
                return false
            }
            if joinedAt == nil && watch.state == "joined" {
                joinedAt = now
                tell("joined - waiting for the game to load")
                closeOpenedTab(tab, tell)
                tab = nil
            }
            if joinedAt == nil && now - t0 > joinS {
                tell("ERROR join_timeout wait_s=\(Int(joinS))")
                return false
            }
            if joinedAt == nil && !started && now - t0 > START_S {
                started = robloxStarting()
                if !started {
                    tell("ERROR roblox_not_started wait_s=\(Int(START_S))")
                    return false
                }
            }
            let loadLeft = max(90.0, t0 + LOAD_S - mono())
            if findPlay() != nil {                          // Play is showing: press it now
                if !pressPlay(watch, stop: stop, tell: tell, timeout: loadLeft, playDue: playDue, presses: presses) {
                    tell("ERROR game_not_started after=play_seen")
                    return false
                }
                return !stop()
            }
            if let j = joinedAt, watch.inMenu || watch.aura != nil || now - j > READY_S {
                if !inGame(watch) {
                    if !pressPlay(watch, stop: stop, tell: tell, timeout: loadLeft, playDue: playDue, presses: presses) {
                        tell("ERROR game_not_started after=joined")
                        return false
                    }
                    return !stop()
                }
                let end = mono() + JOIN_SETTLE_S
                while mono() < end && !stop() { rest(0.2) }
                return !stop()
            }
            let wait = mono() + 1.0
            while mono() < wait && !stop() {
                if joinedAt == nil || !skipLoading(watch, since: joinedAt!) { rest(0.1) }
            }
        }
        return false
    }

    // MARK: item and aura menus

    static let POINTS: [(String, String)] = [
        ("collection", "Collection button"), ("exit_collection", "Close Collections button"),
        ("inventory", "Inventory button"), ("items", "Items tab"), ("search", "Search box"),
        ("slot1", "First item slot"), ("slot2", "Second item slot"), ("use", "Use button"),
    ]
    static let SC = "strange controller", BR = "biome randomizer"

    static let NAME_COLOURS: [String: String] = [SC: "grey", BR: "grey", "merchant teleporter": "gold", "portable crack": "gold"]
    static let NAME_LOOKS: [String: [String]] = ["grey": ["grey", "white"], "gold": ["gold"]]
    static let GOLD = (30, 60)               // hue in degrees (Teleporter and Crack read 44-46)
    static let NAME_INK = 0.02               // share of the read area a name covers
    static let NAME_W = 0.36, NAME_H = 0.2   // half the read area, as a share of the slot pitch

    static let DAILY_POINTS: [(String, String)] = [("daily_claim", "Daily rewards: Claim button"),
                                                   ("daily_close", "Daily rewards: Close button")]
    static let FISH_POINTS: [(String, String)] = [
        ("fishingMinigameFishButton", "Fish button"), ("fishingMinigameResultCloseButton", "Close the catch (X)"),
        ("dialogueSkipDialogue", "Skip dialogue"), ("dialogueChoice[1 of 1]", "Captain Flarg's choice"),
        ("fishingShopSellTab", "Fish shop: Sell tab"), ("fishingShopSellItem[1,1]", "Fish shop: first fish"),
        ("fishingShopSellAllButton", "Fish shop: Sell All"), ("fishingShopSellConfirmSellButton", "Fish shop: Confirm"),
        ("fishingShopCloseButton", "Fish shop: close (X)"),
    ]
    static let MERCHANT_POINTS: [(String, String)] = [
        ("inventoryInvClose", "Inventory: close (X)"), ("merchantShopSetToMaxButton", "Merchant shop: Set to Max"),
        ("merchantShopPurchaseAmountBox", "Merchant shop: amount box"),
        ("merchantShopPurchaseButton", "Merchant shop: Purchase"), ("merchantShopCloseButton", "Merchant shop: close (X)"),
    ]

    /// Built-in button spots (GUIPointsData); a calibrated spot wins.
    static let BUILT_IN: [String: String] = {
        var m: [String: String] = ["play": "loadingPlayButton", "collection": "mainInterfaceCollection",
                                   "exit_collection": "collectionLeftExitButton", "inventory": "mainInterfaceInventory",
                                   "items": "inventoryItemsTab", "search": "inventorySearchContent",
                                   "slot1": "inventoryInvItem[1,1]", "slot2": "inventoryInvItem[1,2]",
                                   "use": "inventoryUseButton", "aura_storage": "mainInterfaceAuraStorage"]
        for (name, _) in FISH_POINTS + MERCHANT_POINTS { m[name] = name }
        m["daily_claim"] = "dailyRewardsClaimButton"
        m["daily_close"] = "dailyRewardsCloseButton"
        m["contract"] = "dialogueChoice[1 of 3]"     // Eden's Contract sits where Jake's Open does
        return m
    }()

    static let DAILY_WAIT_S = 2.0
    static let DAILY_SHOW_S = 10.0
    static let DAILY_LOOK_S = 2.0            // up within a second or two of Play when there is a reward; else it never shows
    static let DAILY_GONE_S = 3.0            // shut this long before it counts as closed
    static let DAILY_STUCK = "stuck"         // it stayed up

    /// "claim" (green Claim up), "claimed" (Claim dimmed) or nil (no window).
    static func dailyState(_ rgbIn: RGBImage? = nil) -> String? {
        guard let rgb = rgbIn ?? Points.grab("dailyRewardsClaimButton"), !rgb.isEmpty else { return nil }
        var dark = 0, claim = 0, claimed = 0
        for i in 0..<rgb.count {
            let r = Int(rgb.px[i * 3]), g = Int(rgb.px[i * 3 + 1]), b = Int(rgb.px[i * 3 + 2])
            if max(r, g, b) < 60 { dark += 1 }
            let greenish = g - r > 40 && g - b > 30 && b >= r - 5      // grass and leaves have less blue than red
            if greenish && g > 200 { claim += 1 }
            if greenish && g > 90 && g < 160 { claimed += 1 }
        }
        let n = Double(rgb.count)
        if Double(dark) / n < 0.5 { return nil }
        if Double(claim) / n > 0.03 { return "claim" }
        if Double(claimed) / n > 0.03 { return "claimed" }
        return nil
    }

    /// Claim if the window shows a live Claim, then close it. nil if no window came up, DAILY_STUCK if it stayed up.
    static func dailyByClicks(halt: () -> Bool = { Game.stopped() }) -> String? {
        var end = mono() + DAILY_LOOK_S * LIMIT
        var state = dailyState()
        while state == nil && mono() < end && !halt() {
            paced(0.5)
            state = dailyState()
        }
        guard let s = state else { return nil }
        if s == "claim" { pressPoint("daily_claim", settle: 1.5) }
        pressPoint("daily_close", settle: 0.6)
        end = mono() + DAILY_SHOW_S
        var gone = mono()
        while mono() - gone < DAILY_GONE_S && mono() < end && !halt() {
            if dailyState() == nil {
                paced(0.3)
            } else {                                   // a slow claim answer shows the window again
                pressPoint("daily_close", settle: 0.6)
                gone = mono()
            }
        }
        return dailyState() == nil ? s : DAILY_STUCK
    }

    /// Daily Rewards left up: claim if Claim is lit, then close it. True if it was up.
    @discardableResult
    static func shutDaily() -> Bool {
        if dailyState() == nil { return false }
        let done = dailyByClicks()
        return done != nil && done != DAILY_STUCK
    }

    /// Use one of each item in `terms` in one Inventory visit. Returns what was used.
    static let ITEM_PASS_S = 90.0

    /// Use one of each item in `terms` in one Inventory visit; nil if the Inventory couldn't be seen.
    /// held() names a biome that must not be rerolled: checked before each Use (a BR can roll one).
    static func itemPass(say tell: @escaping (String) -> Void = { say($0) }, terms: [String] = [BR, SC],
                         held: () -> String? = { nil }) -> [String]? {
        if stopped() || held() != nil { return [] }
        if !Roblox.steadyFront() {
            tell("WARN item_pass_skipped reason=\"Roblox not staying in front\" used=[]")
            return nil
        }
        paced(SETTLE_S)
        var used: [String]? = []
        var unseen = true
        let end = mono() + ITEM_PASS_S * LIMIT
        let late = { stopped() || mono() > end }
        if openByClick("inventory", stopped) && !stopped() && pressPoint("items", settle: 0.3) {
            unseen = false
            for term in terms {
                if late() {
                    if !stopped() { tell("WARN item_pass_timeout s=\(Int(ITEM_PASS_S * LIMIT)) then=close") }
                    break
                }
                let slot = held() != nil ? nil : searchItem(term, tell, late, { paced($0); return true })   // reopens if Use shut it
                if let h = held() {
                    tell("item_held term=\"\(term)\" biome=\"\(h)\"")
                    break
                }
                if let s = slot, !stopped(), pressUse(s, 0.25, { stopped() || held() != nil }) {
                    tell("item_used term=\"\(term)\" slot=\(s + 1)")
                    used?.append(term)
                } else if let h = held() {                  // began while picking: Use not pressed
                    tell("item_held term=\"\(term)\" biome=\"\(h)\"")
                    break
                } else if !stopped() {
                    unseen = unseen || !inventoryShown()
                    tell("WARN item_not_used term=\"\(term)\"")
                }
            }
        }
        if unseen && (used ?? []).isEmpty && !stopped() {
            tell("WARN item_pass_unseen reason=\"Inventory not on screen\"")
            used = nil
        }
        if let i = INTERRUPT, !i().isEmpty { return used }        // left open for the merchant or pop
        leaveInventory()
        return used
    }

    /// Close the Inventory by its own side button, then by its X if it's still up.
    static func leaveInventory() {
        if !stopped() && (windowSeen() || !seesWindows()) { pressPoint("inventory", settle: 0.6) }
        closeInventory()
    }

    // MARK: calibrated points

    /// Saved clicks: [name: [fx, fy, width, height]] (old ones have no size).
    static func rawPoints() -> [String: [Double]] {
        guard let d = Settings.load()["clicks"] as? [String: Any] else { return [:] }
        var out = [String: [Double]]()
        for (k, v) in d { if let a = v as? [NSNumber] { out[k] = a.map { $0.doubleValue } } }
        return out
    }

    /// Calibrated points as [name: (fx, fy)]. A built-in button's only counts at the size it was set at.
    static func loadPoints() -> [String: (Double, Double)] {
        var size: (Int, Int)??
        var out = [String: (Double, Double)]()
        for (name, value) in rawPoints() {
            guard value.count >= 2 else { continue }
            if BUILT_IN[name] != nil {
                if size == nil { size = .some(Roblox.windowSize()) }
                guard let s = size ?? nil, value.count >= 4, Int(value[2]) == s.0, Int(value[3]) == s.1 else { continue }
            }
            out[name] = (value[0], value[1])
        }
        return out
    }

    static func savePoint(_ name: String, _ point: (Double, Double)) {
        var stored = rawPoints()
        var v = [(point.0 * 100000).rounded() / 100000, (point.1 * 100000).rounded() / 100000]
        if let s = Roblox.windowSize() { v += [Double(s.0), Double(s.1)] }
        stored[name] = v
        Settings.save(["clicks": stored.mapValues { $0.map { NSNumber(value: $0) } }])
    }

    /// Back to the built-in spot.
    static func forgetPoint(_ name: String) {
        var stored = rawPoints()
        stored[name] = nil
        Settings.save(["clicks": stored.mapValues { $0.map { NSNumber(value: $0) } }])
    }

    private static func windowRect() -> (Int, Int, Int, Int) {
        let b = clientBox(0, 0, 1, 1)
        return (b.l, b.t, max(1, b.w), max(1, b.h))
    }

    static func toFraction(_ x: Int, _ y: Int) -> (Double, Double) {
        let (left, top, w, h) = windowRect()
        return (Double(x - left) / Double(w), Double(y - top) / Double(h))
    }

    static func toScreen(_ p: (Double, Double)) -> (Int, Int) {
        let (left, top, w, h) = windowRect()
        return (pyRound(Double(left) + p.0 * Double(w)), pyRound(Double(top) + p.1 * Double(h)))
    }

    /// Click a button. False if it has no spot or Roblox won't come forward.
    @discardableResult
    static func pressPoint(_ name: String, settle: Double = 0.3, travel: Double = Input.GLIDE_S) -> Bool {
        if Roblox.findWindow() == nil {
            say("   no Roblox window to click in -- not clicking \(name)")
            return false
        }
        if SIDE.contains(name) { hideChat() }
        guard let at = pointAt(name), Input.click(at.0, at.1, park: false, travel: travel) else { return false }
        paced(settle)
        return true
    }

    /// Screen spot of a button: calibrated, else built in.
    static func pointAt(_ name: String) -> (Int, Int)? {
        let stored = loadPoints()
        if let p = stored[name] { return toScreen(p) }
        if let b = BUILT_IN[name] { return Points.centre(b) }
        return nil
    }

    // MARK: camera

    /// Is Collection up? Looks for the thin bright lines around its list buttons. nil if its box is unknown.
    static func collectionOpen() -> Bool? {
        guard let b = Points.box("collectionLeftScroll") else { return nil }
        let w = b.w, h = b.h
        let img = Screen.grab(IBox(b.l + w / 20, b.t + h * 2 / 5, b.r - w / 20, b.b))
        let H = img.height, W = img.width
        let d = Int(1.5 * (Roblox.window().map { Roblox.windowScale($0) } ?? 1)) + 1     // lines are thicker at a bigger display scale
        if H < 2 * d + 1 || W == 0 { return false }
        var lines = 0
        for y in d..<(H - d) {
            var n = 0
            for x in 0..<W {
                let v = img.mn(x, y)
                if v >= img.mn(x, y - d) + 30 && v >= img.mn(x, y + d) + 30 { n += 1 }
            }
            if Double(n) / Double(W) >= 0.8 { lines += 1 }
        }
        return lines >= 3
    }

    static var afterAlign: (() -> Void)?     // run once after the next camera squaring (daily rewards after joining)
    static var alignFails = 0                // failed squarings in a row

    /// Open and close Collection to square the camera. False if it never opened or shut.
    @discardableResult
    static func alignCamera(_ stop: () -> Bool = { false }) -> Bool {
        if stop() || Roblox.takeForeground() == nil { return false }
        var opened = false
        for go in 1...3 {
            // slow, a fast glide sometimes only hovers it
            if pressPoint("collection", settle: 1.0, travel: 0.6) && seenWithin(collectionOpen, OPEN_LATE_S) { opened = true; break }
            if stop() { return false }
            say("WARN collection_open_failed attempt=\(go)/3")
            if go < 3 && chatOpen() != true { pressChat() }   // chat may cover it unseen: press its button (the 2nd miss undoes it)
            let (x, y) = Input.cursor()
            Input.glide(x + 60, y + 120)                   // off it so the next try hovers fresh
        }
        if !opened {
            alignFails += 1
            return false
        }
        pressPoint("exit_collection", settle: 0.5)
        var broke = false
        for go in 0..<3 {
            if stop() || collectionOpen() != true { broke = true; break }
            // below 1440p the chat covers Exit; its top-bar button hides it.
            say("WARN collection_still_open attempt=\(go + 1)/3 chat=\(go > 0)")
            if !hideChat() && go > 0 { pressChat() }       // chat not seen: press its button anyway
            pressPoint("exit_collection", settle: 0.5)
        }
        if !broke && collectionOpen() == true {
            say("ERROR collection_close_failed tries=3")
            alignFails += 1                                // stuck shut counts too: a rejoin clears it
            return false
        }
        alignFails = 0
        if let go = afterAlign, !stop() {
            afterAlign = nil
            go()
        }
        return !stop()
    }

    static let TILT_STEPS = 20, TILT_STEP = 10       // 200 px down in small relative moves

    /// Hold right click and drag down so the camera looks down from above.
    @discardableResult
    static func tiltUp(_ stop: () -> Bool = { Game.stopped() }) -> Bool {
        guard let w = Roblox.takeForeground(), !stop() else { return false }
        let c = Roblox.clientRect(w)
        Input.moveTo(c.x + c.w / 2, c.y + c.h / 2, settle: 0.2)
        Input.button("right", true)
        paced(0.2)
        for _ in 0..<TILT_STEPS {
            Input.relative(dx: 0, dy: TILT_STEP)
            rest(0.03)
        }
        paced(0.2)
        Input.button("right", false)
        paced(0.3)
        return !stop()
    }

    static let CHAT_BUTTON = (138, 34)       // top bar's chat button from the client's top left, not scaled

    static let OPEN_LATE_S = 2.0              // Collection can open this long after the click

    /// look() isn't false (nil = can't tell counts too) within `s`.
    static func seenWithin(_ look: () -> Bool?, _ s: Double) -> Bool {
        let end = mono() + s * LIMIT
        while look() == false {
            if mono() >= end { return false }
            rest(0.1)
        }
        return true
    }

    static let CHAT_LIT = 0.3
    static let SIDE: Set<String> = ["collection", "inventory", "aura_storage"]     // left side buttons, under the chat

    /// Is the chat window open (its button lit)? nil if it can't be told.
    static func chatOpen() -> Bool? {
        guard let w = Roblox.findWindow() else { return nil }
        let c = Roblox.clientRect(w), s = Roblox.windowScale(w)
        let x = Int(Double(c.x) + Double(CHAT_BUTTON.0) * s), y = Int(Double(c.y) + Double(CHAT_BUTTON.1) * s), r = max(4, Int(12 * s))
        let img = Screen.grab(IBox(x - r, y - r, x + r, y + r))
        if img.isEmpty { return nil }
        var lit = 0
        for i in 0..<img.count where min(img.px[i * 3], img.px[i * 3 + 1], img.px[i * 3 + 2]) > 200 { lit += 1 }
        return Double(lit) / Double(img.count) >= CHAT_LIT
    }

    /// Shut the chat if it's open (it covers the side buttons). True if it was.
    @discardableResult
    static func hideChat() -> Bool {
        guard chatOpen() == true else { return false }
        say("chat_open action=close")
        pressChat()
        return true
    }

    static func pressChat() {
        guard let w = Roblox.findWindow() else { return }
        let c = Roblox.clientRect(w)
        let s = Roblox.windowScale(w)
        Input.click(Int(Double(c.x) + Double(CHAT_BUTTON.0) * s), Int(Double(c.y) + Double(CHAT_BUTTON.1) * s), park: false)
        paced(0.3)
    }

    // MARK: Inventory use

    /// False only when the Inventory is known to be off screen (a cutscene or another window shut it).
    static func inventoryShown() -> Bool { !seesWindows() || inventoryOpen() }

    /// Bring the Inventory back after a cutscene or window shut it. Its search and pick survive.
    static func reopened(_ halt: () -> Bool = { Game.stopped() }) -> Bool {
        if !inventoryShown() { shutDaily() }                // Daily Rewards pops up over it
        let end = mono() + BACK_S * LIMIT
        while !inventoryShown() && mono() < end {           // a cutscene gives it back by itself
            if halt() { return false }
            paced(0.3)
        }
        return inventoryShown() || openByClick("inventory", halt)
    }

    /// Does the Use amount box read 1? A 1 is one narrow upright stroke; a caret is too thin to count.
    static func amountOne() -> Bool {
        guard let rgb = Points.grab("inventoryUseAmount"), !rgb.isEmpty else { return false }
        let h = rgb.height, w = rgb.width
        let part = rgb.crop(w / 10, h / 6, w * 9 / 10, h * 5 / 6)
        let ink = Mask(part) { r, g, b in min(r, g, b) > 150 }
        let rows = (0..<ink.height).filter { ink.rowAny($0) }
        guard let r0 = rows.first, let r1 = rows.last else { return false }
        let tall = Double(r1 - r0 + 1)
        let cols = (0..<ink.width).filter { ink.colAny($0) }
        let strokes = runs(cols, 1).map { $0.1 - $0.0 + 1 }.filter { Double($0) > max(2, 0.12 * tall) }
        return strokes.count == 1 && Double(strokes[0]) < 0.45 * tall
    }

    /// Set the Use amount to n (a 1 is checked by sight); the box keeps the last amount and refuses more than owned.
    static func useOne(_ n: Int = 1) -> Bool {
        if !inventoryShown() { return false }
        if n == 1 && amountOne() { return true }
        if !Points.click("inventoryUseAmount", 0.1) { return false }
        Input.wipe(8)
        for ch in String(n) { Input.typeChar(ch) }
        if n > 1 {
            paced(0.1)
            return inventoryShown()
        }
        return until(amountOne, 0.1, 2.0, { paced($0); return true }) && inventoryShown()
    }

    static let USE_WAIT_S = 5.0
    static let USE_TRIES = 4
    static let BACK_S = 2.0
    static let LOOK_STEADY_S = 1.5
    static let DOUBLE_USE = ["strange controller", "biome randomizer", "biome selector", "merchant teleporter",
                             "portable crack"]     // Use twice so it lands
    static var searched: String?             // the last term searchItem found
    static let SEARCH_TRIES = 3
    static let RESULTS_S = 2.0
    static let SEARCH_S = 40.0               // one search, every try included

    /// The slot's white 'xN' count and name colour, which change when one is used. nil if off screen.
    static func slotLook(_ slot: Int) -> [UInt8]? {
        guard let a = pointAt("slot1"), let b = pointAt("slot2") else { return nil }
        let (x, y) = slot == 0 ? a : b
        let (left, top, _, _) = windowRect()
        let rgb = grabClient()
        if seesWindows() && !inventoryOpen(rgb) { return nil }
        let pitch = hypot(Double(b.0 - a.0), Double(b.1 - a.1))
        let h = Int(pitch / 2)
        let cx = x - left, cy = y - top
        let part = rgb.crop(max(0, cx - h), max(0, cy - h), cx + h, cy + h)
        var out = [UInt8]()
        out.reserveCapacity(part.count + 8)
        for i in 0..<part.count {
            let v = min(part.px[i * 3], part.px[i * 3 + 1], part.px[i * 3 + 2])
            out.append((v > 130 ? 1 : 0) + (v > 170 ? 1 : 0) + (v > 215 ? 1 : 0))
        }
        out.append(contentsOf: Array(nameColour((cx, cy), rgb, pitch).utf8))
        return out
    }

    /// look() once it has held for LOOK_STEADY_S. nil if the Inventory went away.
    static func steady(_ look: () -> [UInt8]?) -> [UInt8]? {
        let end = mono() + 3 * LOOK_STEADY_S * LIMIT
        var last = look(), since = mono()
        while last != nil && mono() - since < LOOK_STEADY_S * LIMIT && mono() < end {
            paced(0.3)
            let now = look()
            if now != last { last = now; since = mono() }
        }
        return last
    }

    /// After a Use press: "used" once the slot changes, "gone" if the Inventory went off screen first, else "same".
    static func useTaken(_ look: () -> [UInt8]?, _ before: [UInt8]) -> String {
        let end = mono() + USE_WAIT_S * LIMIT
        while true {
            guard let now = look() else { return "gone" }
            if now != before { return "used" }
            if mono() >= end { return "same" }
            paced(0.3)
        }
    }

    /// The Inventory went away after Use: open it again and see if the slot changed. nil if it can't be seen.
    static func looksUsed(_ look: () -> [UInt8]?, _ before: [UInt8], _ halt: () -> Bool) -> Bool? {
        if !reopened(halt) { return nil }
        paced(1.0)
        let a = look()
        paced(0.3)
        let b = look()
        guard let a2 = a, let b2 = b, a2 == b2 else { return nil }
        return a2 != before
    }

    /// Is Use live (an item picked)? Unpicked, its word is dimmed but its white corner marks stay bright.
    static func useLit() -> Bool {
        guard let rgb = Points.grab("inventoryUseButton"), !rgb.isEmpty else { return false }
        let h = rgb.height, w = rgb.width
        let part = rgb.crop(w / 5, h / 5, w * 4 / 5, h * 4 / 5)
        var n = 0
        for i in 0..<part.count where min(part.px[i * 3], part.px[i * 3 + 1], part.px[i * 3 + 2]) > 215 { n += 1 }
        return n > 4
    }

    static func useLitAfter(_ want: Bool, _ waitS: Double = 2.0) -> Bool {
        let end = mono() + waitS * LIMIT
        while useLit() != want && mono() < end { paced(0.25) }
        return useLit() == want
    }

    /// Pick a slot so Use is live, never leaving an older pick for Use to spend. False if it won't take.
    static func picked(_ clickSlot: (Double) -> Bool, _ tell: (String) -> Void, _ settle: Double = 0.25) -> Bool {
        var old = useLit()
        for _ in 0..<(old ? 2 : 0) {
            pressPoint("items", settle: 0.3)
            if useLitAfter(false) { old = false; break }
        }
        if old {
            tell("  something is still picked in the Inventory: not pressing Use")
            return false
        }
        for _ in 0..<3 {
            if !clickSlot(settle) { return false }
            if useLitAfter(true, 3.0) { return true }
        }
        tell("  the slot did not get picked: not pressing Use")
        return false
    }

    /// Pick search result `slot`, set the amount to 1, press Use. No waiting to see it taken.
    static func pressUse(_ slot: Int, _ settle: Double = 0.25, _ halt: () -> Bool = { Game.stopped() }) -> Bool {
        if halt() || !pressPoint("slot\(slot + 1)", settle: settle) { return false }
        _ = useOne()
        let double = searched.map { DOUBLE_USE.contains($0) } ?? false
        if halt() || !pressPoint("use", settle: double ? 0.08 : 0.4) { return false }
        if double { pressPoint("use", settle: 0.4, travel: 0) }
        return !stopped()                       // Use is in: a hold starting now is its own roll
    }

    /// Pick search result `slot` (0 or 1), set the amount to 1, press Use. True only once the slot shows one fewer.
    static func useSlot(_ slot: Int, _ tell: (String) -> Void, _ settle: Double = 0.25,
                        _ halt: () -> Bool = { Game.stopped() }, ours: Bool = false, n: Int = 1) -> Bool {
        usePicked({ pressPoint("slot\(slot + 1)", settle: $0) }, { slotLook(slot) }, tell, settle, halt, ours: ours, n: n)
    }

    /// Pick a slot, set the amount to 1, press Use. True only once look() of that slot changes.
    static func usePicked(_ pick: (Double) -> Bool, _ look: () -> [UInt8]?, _ tell: (String) -> Void,
                          _ settle: Double = 0.25, _ halt: () -> Bool = { Game.stopped() }, ours: Bool = false,
                          n: Int = 1) -> Bool {
        for go in 0..<USE_TRIES {
            if halt() || !reopened(halt) { return false }
            let lit = useLit() || (ours && useLitAfter(true, 3.0))
            if ours && !lit {
                if inventoryShown() {
                    tell("WARN use_stopped reason=\"nothing picked, none left?\" attempt=\(go + 1)/\(USE_TRIES)")
                    return false
                }
                continue
            }
            if ((go == 0 && !ours) || !lit) && !picked(pick, tell, settle) {   // later, a lit Use is ours
                if inventoryShown() { return false }
                continue                                                         // it went away mid-pick
            }
            if !useOne(n) { continue }
            guard let before = steady(look), useLit() else { continue }
            if halt() || !pressPoint("use", settle: 0.4) { return false }       // looked again right before Use
            var taken = useTaken(look, before)
            if taken == "gone" {
                var seen = looksUsed(look, before, halt)
                if seen == nil { seen = looksUsed(look, before, halt) }          // a cutscene then a closing window
                taken = seen == nil ? "gone" : (seen! ? "used" : "same")
                if taken == "same" {
                    tell("WARN use_retry reason=\"Inventory shut before Use took\" attempt=\(go + 1)/\(USE_TRIES)")
                    continue
                }
            }
            if taken == "used" { return true }
            if taken == "gone" {
                tell("ERROR use_failed reason=\"Inventory shut after Use, would not reopen\" attempt=\(go + 1)/\(USE_TRIES)")
                return false
            }
            if n > 1 {                                      // more than owned, or than one Use takes
                tell("WARN use_refused amount=\(n)")
                return false
            }
            tell("WARN use_retry reason=\"Use did nothing\" attempt=\(go + 1)/\(USE_TRIES)")
        }
        tell("ERROR use_failed tries=\(USE_TRIES)")
        return false
    }

    /// Type `term` in the Inventory search and return the slot to use (read the same twice), or nil.
    /// Pasted first, typed key by key once a paste didn't show in the box; if the exact name found nothing
    /// though it was in the box, whole-name reads pick the slot.
    static func searchItem(_ term: String, _ tell: (String) -> Void, _ halt: () -> Bool, _ wait: (Double) -> Bool,
                           tries: Int = SEARCH_TRIES) -> Int? {
        searched = nil
        var keys = false, loose = false
        let endAll = mono() + SEARCH_S * LIMIT
        for go in 0..<tries {
            let again = go < tries - 1 ? "retry" : "give_up"
            if halt() { return nil }
            if go > 0 && shutDaily() {              // Daily Rewards can pop over the Inventory after joining
                tell("WARN left_open_closed what=\"Daily Rewards\"")
            }
            if mono() > endAll {
                tell("WARN item_search_timeout term=\"\(term)\" s=\(Int(SEARCH_S * LIMIT))")
                return nil
            }
            if !inventoryShown() && !reopened(halt) {
                tell("ERROR item_search_failed term=\"\(term)\" reason=\"Inventory gone, would not reopen\"")
                return nil
            }
            if go > 0 && !pressPoint("items", settle: 0.3) { return nil }    // a lost Items click leaves Gears up
            if !pressPoint("search", settle: 0.08) || !pressPoint("search", settle: 0.2, travel: 0) { return nil }
            if !inventoryShown() { continue }
            let text = loose ? String(Fuzzy.exact(term).dropFirst().dropLast()) : Fuzzy.exact(term)
            if keys { Input.typeKeys(text) } else { Input.typeTerm(text) }
            _ = wait(0.6)
            var colours = [String]()
            var last: Int?
            let pick = { loose ? namedPick(term) : findItem(term) }
            let end = mono() + RESULTS_S * LIMIT
            while !halt() {
                let (slot, cs) = pick()
                colours = cs
                last = slot
                if let s = slot {
                    _ = wait(0.3)
                    if pick().0 == s && !otherItem(s, term) {   // the grid can still be redrawing or show the last search
                        searched = term
                        if loose { tell("item_search_loose term=\"\(term)\" slot=\(s + 1)") }
                        return s
                    }
                }
                if mono() >= end || colours == ["no Inventory"] { break }
                _ = wait(0.4)
            }
            if halt() { return nil }
            let seen = searchText()                 // no focus or a lost paste leaves the box without it
            keys = keys || !Fuzzy.landed(seen, term)
            let named = last.map { " slot\($0 + 1)=\"\(slotName($0))\"" } ?? ""      // what kept it from being picked
            tell("WARN item_search term=\"\(term)\" results=[\(colours.joined(separator: ","))]"
                 + (colours.isEmpty ? " slot_spots=false" : "") + named + " box=\"\(seen ?? "?")\" attempt=\(go + 1)/\(tries) "
                 + "next=\(again)\(keys ? " typed" : "")\(loose ? " loose" : "")")
            loose = loose || Fuzzy.landed(seen, term)   // the name was in the box and still nothing usable
        }
        return nil
    }

    /// Screen-read name in search result `slot` (0 or 1); "" if there's no item box there.
    static func slotName(_ slot: Int) -> String {
        guard let a = pointAt("slot1"), let b = pointAt("slot2") else { return "" }
        let (left, top, _, _) = windowRect()
        let rgb = grabClient()
        let pitch = hypot(Double(b.0 - a.0), Double(b.1 - a.1))
        let (sx, sy) = slot == 0 ? a : b
        let x = sx - left, y = sy - top
        if !hasBox((x, y), rgb, pitch) { return "" }
        var crop = rgb.crop(max(0, x - Int(0.45 * pitch)), max(0, y - Int(0.25 * pitch)), x + Int(0.45 * pitch), y + Int(0.2 * pitch))
        if pitch < 100 { crop = crop.scaled(2) }        // small print misreads at its own size
        return Merchant.readLines(crop).joined(separator: " ")      // name only: the xN count sits lower
    }

    /// Does result `slot` clearly read as another item's name? An unread or near name doesn't count.
    static func otherItem(_ slot: Int, _ term: String) -> Bool {
        let seen = slotName(slot)
        return Fuzzy.fold(seen).count >= 5 && !Fuzzy.nameIs(seen, term) && !Fuzzy.landed(seen, term)   // a cut-off read is ours
    }

    /// findItem for a loose search: the slot whose whole name reads `term` (and whose colour fits, for SC/BR...).
    static func namedPick(_ term: String) -> (Int?, [String]) {
        let (slot, colours) = findItem(term)
        let named = [0, 1].first { Fuzzy.nameIs(slotName($0), term) }
        return (NAME_COLOURS[term] == nil || slot == named ? named : nil, colours)
    }

    /// What the Inventory search box reads, or nil if it can't be read.
    static func searchText() -> String? {
        guard let b = Points.box("inventorySearchContent") else { return nil }
        return Merchant.readLines(Screen.grab(b)).joined(separator: " ")
    }

    /// Wait `first`, then keep looking until check() holds or `most` seconds have gone.
    static func until(_ check: () -> Bool, _ first: Double, _ most: Double, _ wait: (Double) -> Bool) -> Bool {
        _ = wait(first)
        let end = mono() + (most - first) * LIMIT
        while !check() {
            if mono() >= end { return false }
            _ = wait(0.3)
        }
        return true
    }

    static let OPEN_TRIES = 4
    static let OPEN_WAIT = 1.5

    private static var seesSizes: Set<String>?     // sizes the Inventory has been recognised at

    private static func sizeKey() -> String {
        guard let s = Roblox.windowSize() else { return "" }
        return "\(s.0)x\(s.1)"
    }

    static func seesWindows() -> Bool {
        if seesSizes == nil {
            seesSizes = Set(Settings.load().strings("sees_windows") ?? [])
        }
        return seesSizes?.contains(sizeKey()) ?? false
    }

    static func windowSeen() -> Bool {
        if !inventoryOpen() { return false }
        let key = sizeKey()
        if !key.isEmpty && !seesWindows() {
            seesSizes?.insert(key)
            Settings.save(["sees_windows": (seesSizes ?? []).sorted()])        // keep for next time
        }
        return true
    }

    static var sideOpen: String?             // side window we opened last

    /// Click a side button until its window shows (it's a toggle and cutscenes eat clicks).
    static func openByClick(_ name: String, _ halted: () -> Bool = { false }) -> Bool {
        if sideOpen == name && inventoryOpen() { return true }
        closeInventory()                                // close anything else that's up
        for _ in 0..<OPEN_TRIES {
            if halted() || !pressPoint(name, settle: 0.4) { return false }
            if !windowSeen() {
                shutDaily()                             // Daily Rewards pops up over it
                paced(OPEN_WAIT)
                if !(windowSeen() || !seesWindows()) { continue }
            }
            sideOpen = name
            return true
        }
        return false
    }

    /// Colour of the item name in a slot: "grey", "white", "gold", "hue N" or "empty".
    static func nameColour(_ centre: (Int, Int), _ rgb: RGBImage, _ pitch: Double) -> String {
        let x = centre.0, y = centre.1
        let hx = max(2, Int(pitch * NAME_W)), hy = max(2, Int(pitch * NAME_H))
        let crop = rgb.crop(max(0, x - hx), max(0, y - hy), x + hx + 1, y + hy + 1)
        if crop.isEmpty { return "empty" }
        var grey = 0, white = 0, tint = 0
        var hues = [Double]()
        for i in 0..<crop.count {
            let r = Int(crop.px[i * 3]), g = Int(crop.px[i * 3 + 1]), b = Int(crop.px[i * 3 + 2])
            let val = max(r, g, b), spread = val - min(r, g, b)
            let flat = spread <= 20
            if flat && val >= 120 && val <= 215 { grey += 1 }
            if flat && val > 215 { white += 1 }
            if spread >= 60 && val >= 110 {
                tint += 1
                hues.append(hsvPixel(r, g, b).h)
            }
        }
        var best = "grey", top = grey
        if white > top { best = "white"; top = white }
        if tint > top { best = "tint"; top = tint }
        if Double(top) < NAME_INK * Double(crop.count) { return "empty" }
        if best != "tint" { return best }
        let hue = Int(median(hues)) * 2
        return GOLD.0 <= hue && hue <= GOLD.1 ? "gold" : "hue \(hue)"
    }

    /// Is there an item in the slot? Its 'xN' count is white, bottom right.
    static func hasCount(_ centre: (Int, Int), _ rgb: RGBImage, _ pitch: Double) -> Bool {
        let x = centre.0, y = centre.1
        let crop = rgb.crop(max(0, x), max(0, y + Int(0.12 * pitch)), x + Int(0.42 * pitch), y + Int(0.42 * pitch))
        if crop.isEmpty { return false }
        var n = 0
        for i in 0..<crop.count where min(crop.px[i * 3], crop.px[i * 3 + 1], crop.px[i * 3 + 2]) > 215 { n += 1 }
        return n >= 4
    }

    /// Colour of the name in search result `slot`: its brightest tinted ink. nil if it can't be read.
    static func nameRGB(_ slot: Int) -> (Double, Double, Double)? {
        guard let a = pointAt("slot1"), let b = pointAt("slot2") else { return nil }
        let (left, top, _, _) = windowRect()
        let rgb = grabClient()
        if seesWindows() && !inventoryOpen(rgb) { return nil }
        let pitch = hypot(Double(b.0 - a.0), Double(b.1 - a.1))
        let p = slot == 0 ? a : b
        let x = p.0 - left, y = p.1 - top
        let hx = max(2, Int(pitch * NAME_W)), hy = max(2, Int(pitch * NAME_H))
        let c = rgb.crop(max(0, x - hx), max(0, y - hy), x + hx + 1, y + hy + 1)
        var inks = [(Int, Int, Int)]()
        for i in 0..<c.count {
            let r = Int(c.px[i * 3]), g = Int(c.px[i * 3 + 1]), bl = Int(c.px[i * 3 + 2])
            if max(r, g, bl) - min(r, g, bl) >= 40 { inks.append((r, g, bl)) }
        }
        if inks.count < 5 { return nil }
        let v = inks.map { Double(max($0.0, $0.1, $0.2)) }
        let cut = percentile(v, 80)
        let bright = inks.filter { Double(max($0.0, $0.1, $0.2)) >= cut }
        return (median(bright.map { $0.0 }), median(bright.map { $0.1 }), median(bright.map { $0.2 }))
    }

    /// Which search result is `term` (0, 1 or nil), and what the first three slots read as.
    static func findItem(_ term: String) -> (Int?, [String]) {
        guard let a = pointAt("slot1"), let b = pointAt("slot2") else { return (nil, []) }
        let (left, top, _, _) = windowRect()
        let rgb = grabClient()
        if seesWindows() && !inventoryOpen(rgb) {
            return (nil, ["no Inventory"])          // a cutscene hides it; the world behind can read as a name
        }
        let pitch = hypot(Double(b.0 - a.0), Double(b.1 - a.1))
        let spots = [a, b, (2 * b.0 - a.0, 2 * b.1 - a.1)].map { ($0.0 - left, $0.1 - top) }
        guard let want = NAME_COLOURS[term] else {      // colour unknown: only a lone result is safe
            let colours = spots.map { nameColour($0, rgb, pitch) }
            let filled = spots.map { hasCount($0, rgb, pitch) }
            if filled != [true, false, false] { return (nil, colours) }
            if let learned = itemLooks()[term] {          // its name colour, learned at its first use: nothing else passes
                return (sameLook(colours[0], learned) ? 0 : nil, colours)
            }
            // first use: a grid half under another window shows one item too
            let typed = Fuzzy.landed(searchText(), term)
            if typed && colours[0] != "empty" { learnLook(term, colours[0]) }
            return (typed ? 0 : nil, colours + (typed ? [] : ["not searched"]))
        }
        let boxes = spots.map { hasBox($0, rgb, pitch) }
        let names = spots.prefix(2).map { nameColour($0, rgb, pitch) }
        let colours = zip(boxes, names + [""]).map { "\($0 ? "box" : "no box") \($1)" }
        if !boxes[0] || boxes[2] { return (nil, colours) }  // nothing listed, or the search didn't narrow it down
        var found = [0, 1].filter { boxes[$0] && (NAME_LOOKS[want] ?? []).contains(names[$0]) }
        if found.isEmpty && !boxes[1] && names[0] == "empty" {
            found = [0]             // failsafe: one result whose name didn't read; a wrong colour never passes
        }
        return (found.first, colours)
    }

    private static var looks: [String: String]?

    /// Name colours of items with no fixed one, learned the first time each is used.
    static func itemLooks() -> [String: String] {
        if looks == nil { looks = Settings.load()["item_looks"] as? [String: String] ?? [:] }
        return looks ?? [:]
    }

    static func learnLook(_ term: String, _ look: String) {
        var l = itemLooks()
        l[term] = look
        looks = l
        Settings.save(["item_looks": l])
    }

    static func sameLook(_ a: String, _ b: String) -> Bool {
        if a == b || Set([a, b]) == ["grey", "white"] { return true }
        if a.hasPrefix("hue "), b.hasPrefix("hue "), let x = Int(a.dropFirst(4)), let y = Int(b.dropFirst(4)) {
            let d = abs(x - y) % 360
            return min(d, 360 - d) <= 15
        }
        return false
    }

    /// Is there an item box in this slot? Its four corner marks are bright.
    static func hasBox(_ centre: (Int, Int), _ rgb: RGBImage, _ pitch: Double) -> Bool {
        let x = centre.0, y = centre.1
        let a = Int(0.30 * pitch), b = Int(0.47 * pitch)
        let sq = rgb.crop(max(0, x - b), max(0, y - b), x + b, y + b)
        if sq.height < 2 * b || sq.width < 2 * b { return false }
        let lit = Mask(sq) { r, g, bl in max(r, g, bl) > 90 }
        let n = b - a
        if n <= 0 { return false }
        let W = lit.width, H = lit.height
        let corners = [lit.crop(0, 0, n, n), lit.crop(W - n, 0, W, n), lit.crop(0, H - n, n, H), lit.crop(W - n, H - n, W, H)]
        return corners.filter { $0.mean() >= 0.04 }.count >= 3
    }
}
