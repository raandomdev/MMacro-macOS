import AppKit
import ApplicationServices

/// Background mode, the Mac way (1.4's Windows version runs Roblox in a second Windows session, which macOS has no
/// equivalent for). Roblox stays behind your windows: the macro watches it through a capture of its window alone,
/// and only brings it forward for the moments it presses or clicks, after a pause in your typing. Then the app you
/// were using gets focus back and your pointer goes back where it was.
enum Background {
    static let QUIET_S = 0.8                 // your keyboard and mouse this still before Roblox comes forward
    static let WAIT_S = 4.0                  // or after this long anyway
    static let URGENT_WAIT_S = 0.4           // a reel can't wait: a fish bit
    static let GIVE_BACK_S = 2.5             // no key or click for this long: your app comes back
    static let WATCH_EVERY_S = 0.25

    private static let lock = NSLock()
    private static var _on = false
    private static var borrowed: (app: pid_t, cursor: CGPoint)?    // what to give back
    private static var touched = 0.0         // last key or click while borrowed
    private static var inside = false        // borrowing now (focusing can click, which comes back here)
    private static var watching = false

    static var on: Bool {
        lock.lock(); defer { lock.unlock() }
        return _on
    }

    /// Turn it on or off for a run. Off gives focus back at once.
    static func set(_ v: Bool) {
        lock.lock()
        let was = _on
        _on = v
        let startWatch = v && !watching
        if startWatch { watching = true }
        lock.unlock()
        ScreenCapture.shared.windowOnly = v
        if was && !v { giveBack() }
        if startWatch { runInBackground("mmacro.background") { watch() } }
        if v != was { Log.note("background", v ? "background_on how=\"focus between actions\"" : "background_off") }
    }

    /// Seconds since your last key press, click or pointer move.
    static func userIdle() -> Double {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    /// A key or click is about to go out: Roblox in front for it (after a pause in your typing). True when it is.
    /// urgent: a bite or a held walk, waits less for you.
    @discardableResult
    static func front(urgent: Bool = false) -> Bool {
        lock.lock()
        let isOn = _on, busy = inside
        lock.unlock()
        guard isOn, !busy, let w = Roblox.window() else { return Roblox.inFront() }
        touch()
        if Roblox.frontPID() == w.pid { return true }
        lock.lock(); inside = true; lock.unlock()
        defer { lock.lock(); inside = false; lock.unlock() }
        let end = mono() + (urgent ? URGENT_WAIT_S : WAIT_S)
        while userIdle() < QUIET_S && mono() < end && !Game.ABORT { rest(0.05) }
        let before = Roblox.frontPID(), cursor = CGEvent(source: nil)?.location ?? .zero
        lock.lock()
        if borrowed == nil && before != w.pid { borrowed = (before, cursor) }
        lock.unlock()
        Roblox.forceForeground(w)
        let ok = Roblox.frontPID() == w.pid
        if ok { rest(0.08) }                             // a frame for Roblox to take the keyboard
        touch()
        return ok
    }

    /// Keys and clicks going out now keep Roblox in front a little longer.
    static func touch() {
        lock.lock(); touched = mono(); lock.unlock()
    }

    /// The macro is only watching for a while (waiting for a bite, a biome, the next turn): give focus back soon.
    static func waiting() {
        lock.lock()
        if borrowed != nil { touched = min(touched, mono() - GIVE_BACK_S + 0.5) }
        lock.unlock()
    }

    /// Your app back in front and your pointer where it was.
    static func giveBack() {
        lock.lock()
        let b = borrowed
        borrowed = nil
        lock.unlock()
        guard let (pid, cursor) = b, pid != 0 else { return }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(ax, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if Roblox.frontPID() != pid, let app = NSRunningApplication(processIdentifier: pid) {
            _ = onMain { app.activate() }
        }
        CGWarpMouseCursorPosition(cursor)
        CGAssociateMouseAndMouseCursorPosition(1)
        Log.note("background", "focus_returned app=\"\(NSRunningApplication(processIdentifier: pid)?.localizedName ?? "\(pid)")\"")
    }

    /// Gives focus back once the macro has been quiet a moment, with no key or button held.
    private static func watch() {
        while true {
            rest(WATCH_EVERY_S)
            lock.lock()
            let isOn = _on, due = borrowed != nil && mono() - touched >= GIVE_BACK_S && !inside
            lock.unlock()
            if !isOn {
                lock.lock(); watching = false; lock.unlock()
                return
            }
            if due && !Input.holding() { giveBack() }
        }
    }
}
