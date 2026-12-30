import AppKit
import ApplicationServices
import Darwin

/// One Roblox game window, from the window server.
struct RWindow: Equatable {
    let pid: pid_t
    let id: CGWindowID
    let bounds: CGRect          // global points, top-left origin
    let title: String
    let onScreen: Bool
    var area: Double { Double(bounds.width * bounds.height) }
}

/// Roblox's process, window, focus and size (the Windows version used user32 for all of it).
enum Roblox {
    // The client's executables. The installer and crash handler are closed along with it.
    static let clientNames = ["robloxplayer", "robloxcrashhandl", "robloxcrashhandler"]
    static let bundlePrefix = "com.roblox.robloxplayer"

    struct Proc { let pid: pid_t; let name: String; let started: Double }

    /// Every process of this user (sysctl), as (pid, short name, start time).
    static func allProcesses() -> [Proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        if sysctl(&mib, 4, nil, &size, nil, 0) != 0 || size == 0 { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 8)
        size = procs.count * stride
        if sysctl(&mib, 4, &procs, &size, nil, 0) != 0 { return [] }
        let n = size / stride
        var out = [Proc]()
        for i in 0..<n {
            var p = procs[i]
            let name = withUnsafePointer(to: &p.kp_proc.p_comm) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
            }
            let tv = p.kp_proc.p_un.__p_starttime
            out.append(Proc(pid: p.kp_proc.p_pid, name: name,
                            started: Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6))
        }
        return out
    }

    static func isClient(_ name: String) -> Bool {
        let n = name.lowercased()
        if n.hasPrefix("robloxstudio") { return false }
        return n.hasPrefix("robloxplayer") || n.hasPrefix("robloxcrashhandl")
    }

    /// game.roblox_processes: Roblox client processes of this user.
    static func processes() -> [Proc] {
        let me = ProcessInfo.processInfo.processIdentifier
        var found = allProcesses().filter { isClient($0.name) && $0.pid != me }
        let known = Set(found.map { $0.pid })
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier?.lowercased(), id.hasPrefix(bundlePrefix), !known.contains(app.processIdentifier) {
                found.append(Proc(pid: app.processIdentifier, name: app.localizedName ?? "RobloxPlayer",
                                  started: app.launchDate?.timeIntervalSince1970 ?? 0))
            }
        }
        return found
    }

    /// The game player processes only (what loaded_already looks at).
    static func players() -> [Proc] {
        processes().filter { $0.name.lowercased().hasPrefix("robloxplayer") && !$0.name.lowercased().contains("install") }
    }

    // MARK: windows

    private static func windowList(_ options: CGWindowListOption) -> [[String: Any]] {
        (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    private static func rect(_ info: [String: Any]) -> CGRect {
        guard let d = info[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: d as CFDictionary) else { return .zero }
        return r
    }

    static func findWindow() -> RWindow? {
        let pids = Set(processes().map { $0.pid })
        if pids.isEmpty { return nil }
        let wins = windowList([.optionAll, .excludeDesktopElements])
        var candidates = [RWindow]()
        for w in wins {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (w[kCGWindowLayer as String] as? Int ?? 0) == 0 else { continue }
            let r = rect(w)
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            if min(r.width, r.height) < 200 || alpha <= 0 { continue }
            let on = w[kCGWindowIsOnscreen as String] as? Bool ?? false
            candidates.append(RWindow(pid: pid, id: w[kCGWindowNumber as String] as? CGWindowID ?? 0, bounds: r,
                                      title: w[kCGWindowName as String] as? String ?? "", onScreen: on))
        }
        if candidates.isEmpty {
            whyNoWindow(pids)
            return nil
        }
        let shown = candidates.filter { $0.onScreen }
        return (shown.isEmpty ? candidates : shown).max { $0.area < $1.area }
    }

    private static var toldNoWindow = -1e9

    private static func whyNoWindow(_ pids: Set<pid_t>) {
        if mono() - toldNoWindow < 60 { return }
        toldNoWindow = mono()
        let seen = windowList([.optionAll]).filter { pids.contains($0[kCGWindowOwnerPID as String] as? pid_t ?? -1) }
            .map { "layer \($0[kCGWindowLayer as String] ?? "?") \(rect($0))" }
        say("   no Roblox window: our client processes \(pids.sorted()), their windows \(seen.isEmpty ? "none" : seen.joined(separator: ", "))")
    }

    private static var cached: (Double, RWindow?) = (-1e9, nil)
    private static let cacheLock = NSLock()

    /// Cached Roblox window, looked up at most once a second.
    static func window() -> RWindow? {
        cacheLock.lock()
        let c = cached
        cacheLock.unlock()
        if mono() - c.0 > 1.0 || c.1 == nil {
            let w = findWindow()
            cacheLock.lock()
            cached = (mono(), w)
            cacheLock.unlock()
            return w
        }
        return c.1
    }

    static func refresh(_ w: RWindow?) {
        cacheLock.lock()
        cached = (mono(), w)
        cacheLock.unlock()
    }

    static func resetCache() {
        cacheLock.lock()
        cached = (-1e9, nil)
        cacheLock.unlock()
    }

    /// Height of a standard title bar on this macOS.
    static let titleBar: CGFloat = {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let content = NSWindow.contentRect(forFrameRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable])
        return max(0, frame.height - content.height)
    }()

    static func fullscreen(_ w: RWindow) -> Bool {
        let (_, screen) = ScreenCapture.display(for: w.bounds)
        return abs(w.bounds.width - screen.width) < 1 && abs(w.bounds.height - screen.height) < 1
            && abs(w.bounds.minX - screen.minX) < 1 && abs(w.bounds.minY - screen.minY) < 1
    }

    /// Client (left, top, width, height) in screen points: the window less its title bar.
    static func clientRect(_ w: RWindow) -> (x: Int, y: Int, w: Int, h: Int) {
        let bar = fullscreen(w) ? 0 : Int(titleBar.rounded())
        return (Int(w.bounds.minX.rounded()), Int(w.bounds.minY.rounded()) + bar, Int(w.bounds.width.rounded()),
                max(0, Int(w.bounds.height.rounded()) - bar))
    }

    /// Screen points per Roblox layout unit. Roblox lays out in points on a Mac.
    static func windowScale(_ w: RWindow) -> Double { 1.0 }

    /// Client size in Roblox's own units.
    static func windowSize() -> (Int, Int)? {
        guard let w = findWindow() else { return nil }
        let c = clientRect(w)
        return (c.w, c.h)
    }

    // MARK: focus

    static func frontPID() -> pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }

    /// Is Roblox in front?
    static func inFront() -> Bool {
        guard let w = window() else { return false }
        return frontPID() == w.pid
    }

    private static func axWindow(_ w: RWindow) -> AXUIElement? {
        let app = AXUIElementCreateApplication(w.pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return nil }
        var best: AXUIElement?, bestD = Double.infinity
        for el in list {
            guard let f = axFrame(el) else { continue }
            let d = Double(abs(f.minX - w.bounds.minX) + abs(f.minY - w.bounds.minY) + abs(f.width - w.bounds.width)
                           + abs(f.height - w.bounds.height))
            if d < bestD { bestD = d; best = el }
        }
        return best ?? list.first
    }

    private static func axFrame(_ el: AXUIElement) -> CGRect? {
        var pv: CFTypeRef?, sv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sv) == .success else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        // swiftlint:disable force_cast
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        // swiftlint:enable force_cast
        return CGRect(origin: p, size: s)
    }

    private static func axBool(_ el: AXUIElement, _ attr: String) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return false }
        return (v as? Bool) ?? false
    }

    /// Bring the window to the front.
    @discardableResult
    static func forceForeground(_ w: RWindow) -> Bool {
        let ax = AXUIElementCreateApplication(w.pid)
        if let win = axWindow(w) {
            if axBool(win, kAXMinimizedAttribute) {
                AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementPerformAction(win, kAXRaiseAction as CFString)
        }
        AXUIElementSetAttributeValue(ax, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if frontPID() == w.pid { return true }
        if let app = NSRunningApplication(processIdentifier: w.pid) {
            onMain {
                NSApp.yieldActivation(to: app)
                _ = app.activate(from: NSRunningApplication.current, options: [])
            }
            rest(0.05)
            if frontPID() != w.pid {
                _ = app.activate(options: [.activateAllWindows])
            }
        }
        return frontPID() == w.pid
    }

    static func focus(verify: Bool = true) throws -> RWindow {
        guard let w = findWindow() else {
            throw MacroError.runtime("No Roblox game window. Is it running and not minimised?")
        }
        refresh(w)
        if frontPID() == w.pid { return w }
        if Background.on && Background.front() { return w }     // after a pause in your typing, given back later
        forceForeground(w)
        Game.paced(Game.SETTLE_S)
        if verify && frontPID() != w.pid {
            throw MacroError.runtime("Roblox would not come forward (front app is \(frontPID()), wanted \(w.pid))")
        }
        return w
    }

    /// Get Roblox in front, retrying; the window, or nil.
    @discardableResult
    static func takeForeground(tries: Int = 5, gap: Double = 0.35) -> RWindow? {
        var last: Error?
        for _ in 0..<max(1, tries) {
            do { return try focus(verify: true) } catch { last = error; Game.paced(gap) }
        }
        if clickToFront() { return window() }
        say("   Roblox would not come to the front: \(last.map { "\($0)" } ?? "?")")
        return nil
    }

    static let FRONT_CLICK = "merchantShopCloseButton"     // a dead spot, top right
    static let FRONT_CLICK_EVERY = 5.0
    private static var clickedFront = -1e9

    /// The pid owning the front-most window under a screen point (ours are skipped), or nil.
    static func pidAt(_ x: Int, _ y: Int) -> pid_t? {
        let me = ProcessInfo.processInfo.processIdentifier
        let p = CGPoint(x: x, y: y)
        for w in windowList([.optionOnScreenOnly, .excludeDesktopElements]) {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me else { continue }
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            if layer < 0 || layer >= 1000 || alpha <= 0.01 { continue }
            if (w[kCGWindowOwnerName as String] as? String) == "Window Server" { continue }
            if rect(w).contains(p) { return pid }
        }
        return nil
    }

    /// Click a dead spot on Roblox to bring it forward, if nothing covers it. True if it worked.
    static func clickToFront() -> Bool {
        if mono() - clickedFront < FRONT_CLICK_EVERY { return false }
        clickedFront = mono()
        guard let w = findWindow(), let at = Points.centre(FRONT_CLICK) else { return false }
        if pidAt(at.0, at.1) != w.pid {
            say("   Roblox would not come forward, and something covers the spot to click it: not clicked")
            return false
        }
        say("   Roblox would not come forward: clicking it (merchant shop X, twice)")
        Input.glide(at.0, at.1)
        for _ in 0..<2 {
            Input.button("left", true)
            rest(0.05)
            Input.button("left", false)
            rest(0.2)
        }
        _ = try? focus(verify: false)
        return inFront()
    }

    /// Roblox in front and staying there for `hold` s. False if it never sticks.
    static func steadyFront(hold: Double = 0.6, tries: Int = 5) -> Bool {
        for _ in 0..<max(1, tries) {
            if takeForeground(tries: 2) == nil { continue }
            let end = mono() + hold * Game.LIMIT
            while inFront() {
                if mono() > end { return true }
                rest(0.05)
            }
        }
        return false
    }

    // MARK: alive, frozen, closed

    static let GONE_S = 15.0
    private static var windowSeen = 0.0

    static func running() -> Bool {
        let up = window() != nil
        if up { windowSeen = mono() }
        return up
    }

    /// Closed for sure. One look can miss the window while a rejoin redraws it.
    static func gone() -> Bool { !running() && mono() - windowSeen > GONE_S }

    static let HUNG_S = 300.0
    private static var hungSince: Double?

    /// The app answers no Accessibility request in 2 s ("Not Responding").
    static func notResponding(_ pid: pid_t) -> Bool {
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 2.0)
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(ax, kAXRoleAttribute as CFString, &v)
        return err == .cannotComplete
    }

    /// Not responding for HUNG_S in a row?
    static func hung() -> Bool {
        let isHung: Bool
        if let w = window(), AXIsProcessTrusted() { isHung = notResponding(w.pid) } else { isHung = false }
        if !isHung { hungSince = nil; return false }
        if hungSince == nil { hungSince = mono() }
        return mono() - (hungSince ?? mono()) >= HUNG_S
    }

    /// Kill Roblox clients until the game window is gone. True once it is.
    @discardableResult
    static func close(wait: Double = 15.0) -> Bool {
        let end = mono() + wait
        while true {
            let left = processes()
            if left.isEmpty {
                resetCache()                        // the cached window is gone: the next look is a real one
                return true
            }
            for p in left { kill(p.pid, SIGKILL) }
            rest(0.5)
            resetCache()
            if !running() { return true }
            if mono() >= end { return false }
        }
    }

    /// Roblox can't be elevated past MMacro on a Mac; kept for the Start checks.
    static func elevated() -> Bool { false }

    // MARK: window size

    static let FIT_SIZES: [(Int, Int)] = [(1920, 1080), (1920, 1009), (1366, 768), (1366, 697)]

    /// Resize an odd-sized Roblox window to the biggest known size that fits. True if at a known size.
    @discardableResult
    static func fit(say tell: (String) -> Void = { say($0) }) -> Bool {
        guard let w = findWindow() else { return false }
        let known = Points.sizes()
        let c = clientRect(w)
        if Points.storedSize(Points.Size(w: c.w, h: c.h)) != nil { return true }
        if c.w <= 0 || c.h <= 0 { return false }
        if fullscreen(w) {
            tell("Roblox is fullscreen at \(c.w)x\(c.h), a size the buttons are not made for: leave fullscreen "
                 + "(Ctrl+Cmd+F or the green button) for a normal window and MMacro sizes it to 1080p")
            return false
        }
        guard AXIsProcessTrusted(), let win = axWindow(w) else {
            tell("Roblox's window could not be sized: MMacro needs Accessibility access")
            return false
        }
        let (_, display) = ScreenCapture.display(for: w.bounds)
        let screens: [(frame: CGRect, visible: CGRect, bounds: CGRect)] = onMain {
            NSScreen.screens.map { s in
                let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                return (s.frame, s.visibleFrame, id.map { CGDisplayBounds($0) } ?? .null)
            }
        }
        guard let screen = screens.first(where: { $0.bounds == display }) ?? screens.first else { return false }
        let vis = screen.visible, full = screen.frame
        // Cocoa's bottom-left visible frame into global top-left points
        let primary = screens.first?.frame.height ?? full.height
        let work = CGRect(x: vis.minX, y: primary - vis.maxY, width: vis.width, height: vis.height)
        let frameW = Int(w.bounds.width.rounded()), frameH = Int(w.bounds.height.rounded())
        // the first FIT_SIZES that fits, else the biggest other known size that does
        let others = known.filter { k in !FIT_SIZES.contains { $0 == k } }.sorted { $0.0 * $0.1 > $1.0 * $1.1 }
        for (tw, th) in FIT_SIZES + others {
            let ow = tw + frameW - c.w, oh = th + frameH - c.h
            if CGFloat(ow) > work.width || CGFloat(oh) > work.height { continue }
            var pos = CGPoint(x: work.minX + (work.width - CGFloat(ow)) / 2, y: work.minY + (work.height - CGFloat(oh)) / 2)
            var size = CGSize(width: ow, height: oh)
            if let pv = AXValueCreate(.cgPoint, &pos) { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, pv) }
            if let sv = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sv) }
            for _ in 0..<20 {
                rest(0.1)
                if let now = findWindow(), clientRect(now).w == tw && clientRect(now).h == th {
                    refresh(now)
                    tell("Roblox window \(c.w)x\(c.h) made \(tw)x\(th), where every button is known exactly")
                    return true
                }
            }
            tell("Roblox would not take the size \(tw)x\(th)")
            return false
        }
        tell("no known size fits this monitor (\(Int(work.width))x\(Int(work.height)) free for the window): the buttons "
             + "are scaled from the nearest one")
        return false
    }

    // MARK: browsers (rejoin through browser)

    static let browserIDs = ["com.google.chrome", "com.apple.safari", "com.microsoft.edgemac", "com.brave.browser",
                             "com.operasoftware.opera", "org.mozilla.firefox", "com.vivaldi.vivaldi",
                             "company.thebrowser.browser", "org.chromium.chromium", "io.gitlab.librewolf-community",
                             "net.waterfox.waterfox", "one.ablaze.floorp", "app.zen-browser.zen"]

    /// [window id: (pid, title)] of every visible browser window.
    static func browserWindows() -> [CGWindowID: (pid_t, String)] {
        var pids = Set<pid_t>()
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier?.lowercased(), browserIDs.contains(where: { id.hasPrefix($0) }) {
                pids.insert(app.processIdentifier)
            }
        }
        var out = [CGWindowID: (pid_t, String)]()
        for w in windowList([.optionOnScreenOnly, .excludeDesktopElements]) {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (w[kCGWindowLayer as String] as? Int ?? 0) == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { continue }
            out[id] = (pid, w[kCGWindowName as String] as? String ?? "")
        }
        return out
    }

    static func windowTitle(_ id: CGWindowID) -> String? {
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first
        else { return nil }
        return info[kCGWindowName as String] as? String ?? ""
    }

    static func frontWindowID(of pid: pid_t) -> CGWindowID? {
        for w in windowList([.optionOnScreenOnly, .excludeDesktopElements]) {
            if (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int ?? 0) == 0 {
                return w[kCGWindowNumber as String] as? CGWindowID
            }
        }
        return nil
    }

    static func activate(pid: pid_t) -> Bool {
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(ax, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if frontPID() != pid, let app = NSRunningApplication(processIdentifier: pid) {
            _ = app.activate(options: [.activateAllWindows])
        }
        rest(0.1)
        return frontPID() == pid
    }
}
