import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Keys and the mouse, sent as Quartz events (the Windows version used SendInput).
/// Needs Accessibility access (System Settings > Privacy & Security > Accessibility).
enum Input {
    static let lock = NSRecursiveLock()        // so another thread's combo (the clip key) isn't cut into
    static let source = CGEventSource(stateID: .hidSystemState)

    /// Mac virtual key codes for the keys the macro presses.
    static let VK: [String: CGKeyCode] = [
        "w": CGKeyCode(kVK_ANSI_W), "a": CGKeyCode(kVK_ANSI_A), "s": CGKeyCode(kVK_ANSI_S), "d": CGKeyCode(kVK_ANSI_D),
        "q": CGKeyCode(kVK_ANSI_Q), "e": CGKeyCode(kVK_ANSI_E), "f": CGKeyCode(kVK_ANSI_F), " ": CGKeyCode(kVK_Space),
        "shift": CGKeyCode(kVK_Shift), "ctrl": CGKeyCode(kVK_Control), "r": CGKeyCode(kVK_ANSI_R),
        "enter": CGKeyCode(kVK_Return), "esc": CGKeyCode(kVK_Escape), "\\": CGKeyCode(kVK_ANSI_Backslash),
        "oem5": CGKeyCode(kVK_ANSI_Backslash), "o": CGKeyCode(kVK_ANSI_O), "i": CGKeyCode(kVK_ANSI_I),
        "backspace": CGKeyCode(kVK_Delete), "delete": CGKeyCode(kVK_ForwardDelete),
        "end": CGKeyCode(kVK_End), "left": CGKeyCode(kVK_LeftArrow), "right": CGKeyCode(kVK_RightArrow),
        // aura skill keys (Quest Board's Player Hunt)
        "v": CGKeyCode(kVK_ANSI_V), "t": CGKeyCode(kVK_ANSI_T), "z": CGKeyCode(kVK_ANSI_Z), "x": CGKeyCode(kVK_ANSI_X),
    ]

    /// Modifier keys that may be left down; lifted if so.
    static let STUCK: [CGKeyCode] = [CGKeyCode(kVK_Command), CGKeyCode(kVK_RightCommand), CGKeyCode(kVK_Option),
                                      CGKeyCode(kVK_RightOption), CGKeyCode(kVK_Shift), CGKeyCode(kVK_RightShift),
                                      CGKeyCode(kVK_Control), CGKeyCode(kVK_RightControl), CGKeyCode(kVK_Function),
                                      CGKeyCode(kVK_Tab), CGKeyCode(kVK_LeftArrow), CGKeyCode(kVK_RightArrow),
                                      CGKeyCode(kVK_UpArrow), CGKeyCode(kVK_DownArrow)]

    /// US-layout key for each character typed into Roblox's text boxes, and whether Shift goes with it.
    /// The character itself is attached to the event too, so another layout still types the right one.
    static let CHARS: [Character: (CGKeyCode, Bool)] = {
        var m = [Character: (CGKeyCode, Bool)]()
        let letters: [(Character, Int)] = [("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D),
            ("e", kVK_ANSI_E), ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("i", kVK_ANSI_I),
            ("j", kVK_ANSI_J), ("k", kVK_ANSI_K), ("l", kVK_ANSI_L), ("m", kVK_ANSI_M), ("n", kVK_ANSI_N),
            ("o", kVK_ANSI_O), ("p", kVK_ANSI_P), ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S),
            ("t", kVK_ANSI_T), ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X),
            ("y", kVK_ANSI_Y), ("z", kVK_ANSI_Z)]
        for (ch, code) in letters {
            m[ch] = (CGKeyCode(code), false)
            m[Character(ch.uppercased())] = (CGKeyCode(code), true)
        }
        let plain: [(Character, Int)] = [("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3),
            ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8),
            ("9", kVK_ANSI_9), (" ", kVK_Space), ("-", kVK_ANSI_Minus), ("=", kVK_ANSI_Equal),
            ("[", kVK_ANSI_LeftBracket), ("]", kVK_ANSI_RightBracket), ("\\", kVK_ANSI_Backslash),
            (";", kVK_ANSI_Semicolon), ("'", kVK_ANSI_Quote), (",", kVK_ANSI_Comma), (".", kVK_ANSI_Period),
            ("/", kVK_ANSI_Slash), ("`", kVK_ANSI_Grave)]
        for (ch, code) in plain { m[ch] = (CGKeyCode(code), false) }
        let shifted: [(Character, Int)] = [(")", kVK_ANSI_0), ("!", kVK_ANSI_1), ("@", kVK_ANSI_2), ("#", kVK_ANSI_3),
            ("$", kVK_ANSI_4), ("%", kVK_ANSI_5), ("^", kVK_ANSI_6), ("&", kVK_ANSI_7), ("*", kVK_ANSI_8),
            ("(", kVK_ANSI_9), ("_", kVK_ANSI_Minus), ("+", kVK_ANSI_Equal), ("{", kVK_ANSI_LeftBracket),
            ("}", kVK_ANSI_RightBracket), ("|", kVK_ANSI_Backslash), (":", kVK_ANSI_Semicolon),
            ("\"", kVK_ANSI_Quote), ("<", kVK_ANSI_Comma), (">", kVK_ANSI_Period), ("?", kVK_ANSI_Slash),
            ("~", kVK_ANSI_Grave)]
        for (ch, code) in shifted { m[ch] = (CGKeyCode(code), true) }
        return m
    }()

    static var down = Set<String>()
    private static var heldButtons = Set<String>()
    private static var heldFlags: CGEventFlags = []

    /// Keys refused because Roblox wasn't in front (Python raised NotFocused).
    static var missed = 0

    static var trusted: Bool { AXIsProcessTrusted() }

    static func askTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: focus before keys

    static let FRONT_EVERY = 2.0                   // min s between focus grabs
    private static var tookFront = -1e9

    /// Make sure Roblox is in front before a key goes out, pulling it forward if needed. False: key not sent.
    @discardableResult
    static func waitForFront(grace: Double = 3.0, take: Bool = true) -> Bool {
        if Background.on {                           // Roblox is behind your windows on purpose: borrow the front
            if Background.front() { return true }
            missed += 1
            say("   Roblox would not come forward for a key (Background mode)")
            return false
        }
        let end = mono() + grace
        while !Roblox.inFront() {
            if mono() > end {
                if take && mono() - tookFront > FRONT_EVERY {
                    tookFront = mono()
                    _ = try? Roblox.focus(verify: false)
                    if Roblox.inFront() || Roblox.clickToFront() { return true }
                }
                missed += 1
                say("   Roblox is not the window in front; key not sent")
                return false
            }
            rest(0.05)
        }
        return true
    }

    // MARK: keyboard

    private static func modifierFlag(_ code: CGKeyCode) -> CGEventFlags? {
        switch Int(code) {
        case kVK_Shift, kVK_RightShift: return .maskShift
        case kVK_Control, kVK_RightControl: return .maskControl
        case kVK_Option, kVK_RightOption: return .maskAlternate
        case kVK_Command, kVK_RightCommand: return .maskCommand
        case kVK_Function: return .maskSecondaryFn
        default: return nil
        }
    }

    /// One key event. Modifiers held by us ride along on every event.
    static func send(_ code: CGKeyCode, down isDown: Bool, extra: CGEventFlags = [], text: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let f = modifierFlag(code) {
            if isDown { heldFlags.insert(f) } else { heldFlags.remove(f) }
        }
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown) else { return }
        var flags = heldFlags.union(extra)
        if modifierFlag(code) == nil { flags.remove(.maskSecondaryFn) }
        e.flags = flags
        if let t = text {
            let units = Array(t.utf16)
            e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        e.post(tap: .cghidEventTap)
        if Background.on { Background.touch() }
    }

    /// A key or mouse button the macro still holds down.
    static func holding() -> Bool { !down.isEmpty || !heldButtons.isEmpty }

    @discardableResult
    static func keyDown(_ key: String) -> Bool {
        guard let code = VK[key] else { return false }
        if !waitForFront() { return false }
        send(code, down: true, text: key.count == 1 ? key : nil)
        down.insert(key)
        return true
    }

    static func keyUp(_ key: String) {
        guard let code = VK[key] else { return }
        send(code, down: false, text: key.count == 1 ? key : nil)
        down.remove(key)
    }

    /// Press and let go (pynput's press/release).
    @discardableResult
    static func tap(_ key: String, hold: Double? = nil, gap: Double? = nil) -> Bool {
        if !waitForFront() { return false }
        lock.lock()
        if let code = VK[key] {
            send(code, down: true, text: key.count == 1 ? key : nil)
            Game.paced(hold ?? 0.03)
            send(code, down: false, text: key.count == 1 ? key : nil)
        } else if key.count == 1, let ch = key.first {
            typeChar(ch, hold: hold ?? 0.03)
        }
        lock.unlock()
        Game.paced(gap ?? Game.STEP_DELAY)
        return true
    }

    /// Type one character into whatever has focus in Roblox.
    @discardableResult
    static func typeChar(_ ch: Character, hold: Double = 0.03) -> Bool {
        if !waitForFront() { return false }
        let (code, shift) = CHARS[ch] ?? (CGKeyCode(kVK_ANSI_A), false)
        let text = String(ch)
        lock.lock()
        defer { lock.unlock() }
        if shift { send(CGKeyCode(kVK_Shift), down: true) }
        send(code, down: true, extra: shift ? .maskShift : [], text: text)
        Game.paced(hold)
        send(code, down: false, extra: shift ? .maskShift : [], text: text)
        if shift { send(CGKeyCode(kVK_Shift), down: false) }
        return true
    }

    static let CLEAR_TAPS = 40                 // clears the old search (aura names run to 31 chars)

    static let PASTE_READ_S = 0.5              // Roblox reads the pasteboard a moment after Cmd+V (slow PCs: later)

    /// Put `term` in the search box: pasted in one go, typed key by key if the pasteboard can't be used.
    /// The player's pasteboard is put back afterwards.
    static func typeTerm(_ term: String, clear: Bool = true) {
        if !pasteTerm(term, clear: clear) { typeKeys(term, clear: clear) }
    }

    /// Paste through the pasteboard, marked transient so clipboard managers skip it. False if it couldn't be set.
    static func pasteTerm(_ term: String, clear: Bool = true) -> Bool {
        let pb = NSPasteboard.general
        // copy every item's data out first: the items themselves die with clearContents()
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        let item = NSPasteboardItem()
        item.setString(term, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pb.clearContents()
        guard pb.writeObjects([item]) else {
            restore(pb, saved)
            return false
        }
        defer { restore(pb, saved) }
        if clear { clearBox() }
        if !waitForFront() { return true }      // nothing could go in: typing it would fail the same way
        lock.lock()
        send(CGKeyCode(kVK_Command), down: true)
        send(CGKeyCode(kVK_ANSI_V), down: true, extra: .maskCommand)
        rest(0.01)
        send(CGKeyCode(kVK_ANSI_V), down: false, extra: .maskCommand)
        send(CGKeyCode(kVK_Command), down: false)
        lock.unlock()
        Game.held(PASTE_READ_S)
        return true
    }

    private static func restore(_ pb: NSPasteboard, _ saved: [[(NSPasteboard.PasteboardType, Data)]]) {
        pb.clearContents()
        let items = saved.map { pairs -> NSPasteboardItem in
            let i = NSPasteboardItem()
            for (t, d) in pairs { i.setData(d, forType: t) }
            return i
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }

    private static func clearBox() { wipe(CLEAR_TAPS) }

    /// n Backspace then n Delete, as the caret may be mid-text. If Delete is the player's clip key, each would
    /// save a clip: End then 2n Backspace instead.
    static func wipe(_ n: Int, hold: Double = 0.01) {
        let cfg = Settings.load()
        let clipKey = cfg.string("clip_keys").trimmed.lowercased()
        let clip = cfg.bool("clip_key_on") && ["delete", "del", "forwarddelete"].contains(clipKey)
        let keys = clip ? ["end"] + Array(repeating: "backspace", count: 2 * n)
            : Array(repeating: "backspace", count: n) + Array(repeating: "delete", count: n)
        for key in keys { tap(key, hold: hold, gap: hold) }
    }

    /// Type `term` key by key (the fallback when the pasteboard can't be used).
    static func typeKeys(_ term: String, clear: Bool = true) {
        if clear { clearBox() }
        for ch in term {
            typeChar(ch, hold: 0.06)                    // a slow game loses letters typed faster
            Game.paced(2 * Game.STEP_DELAY)
        }
    }

    /// Lift any modifier or arrow key left down.
    static func liftStuck() {
        for code in STUCK where CGEventSource.keyState(.combinedSessionState, key: code) {
            send(code, down: false)
        }
        lock.lock()
        heldFlags = []
        lock.unlock()
    }

    /// All keys up, focusing Roblox first if any are held.
    static func releaseAll(focus: Bool = true) {
        if focus && !down.isEmpty {
            _ = try? Roblox.focus(verify: false)
            rest(0.15)
        }
        for (_, code) in VK {
            send(code, down: false)
            rest(0.005)
        }
        for b in heldButtons { button(b, false) }
        down.removeAll()
        liftStuck()
    }

    // MARK: mouse

    static func cursor() -> (Int, Int) {
        let p = CGEvent(source: nil)?.location ?? .zero
        return (Int(p.x.rounded()), Int(p.y.rounded()))
    }

    private static func cgButton(_ name: String) -> CGMouseButton {
        switch name {
        case "right": return .right
        case "middle": return .center
        default: return .left
        }
    }

    private static func moveType() -> (CGEventType, CGMouseButton) {
        if heldButtons.contains("left") { return (.leftMouseDragged, .left) }
        if heldButtons.contains("right") { return (.rightMouseDragged, .right) }
        if heldButtons.contains("middle") { return (.otherMouseDragged, .center) }
        return (.mouseMoved, .left)
    }

    static let MOVE_DELAY_S = 0.15             // pause after a move before acting there

    /// Move the pointer, then wait `settle` so Roblox notices.
    @discardableResult
    static func moveTo(_ x: Int, _ y: Int, settle: Double = MOVE_DELAY_S) -> Bool {
        if Background.on { Background.front() }      // your pointer is saved first, and put back after
        lock.lock()
        let (type, btn) = moveType()
        let from = cursor()
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y),
                        mouseButton: btn)
        e?.setIntegerValueField(.mouseEventDeltaX, value: Int64(x - from.0))
        e?.setIntegerValueField(.mouseEventDeltaY, value: Int64(y - from.1))
        e?.post(tap: .cghidEventTap)
        lock.unlock()
        if settle > 0 { rest(settle) }
        return e != nil
    }

    /// A relative move (Roblox locks the pointer during a camera drag, so the delta is what counts).
    static func relative(dx: Int, dy: Int) {
        if Background.on { Background.front(urgent: true) }
        lock.lock()
        defer { lock.unlock() }
        let (type, btn) = moveType()
        let c = cursor()
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: CGPoint(x: c.0 + dx, y: c.1 + dy),
                        mouseButton: btn)
        e?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        e?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        e?.post(tap: .cghidEventTap)
    }

    /// Press or release a mouse button where the pointer is. A left press over a rolled aura's Equip/Delete is never sent.
    @discardableResult
    static func button(_ name: String, _ isDown: Bool) -> Bool {
        if Background.on && isDown { Background.front(urgent: true) }     // a reel click can't wait long
        if isDown && name == "left" && Game.rollInWay() { return false }
        lock.lock()
        defer { lock.unlock() }
        let at = CGEvent(source: nil)?.location ?? .zero
        let type: CGEventType
        switch (name, isDown) {
        case ("right", true): type = .rightMouseDown
        case ("right", false): type = .rightMouseUp
        case ("middle", true): type = .otherMouseDown
        case ("middle", false): type = .otherMouseUp
        case (_, true): type = .leftMouseDown
        default: type = .leftMouseUp
        }
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at,
                              mouseButton: cgButton(name)) else { return false }
        e.setIntegerValueField(.mouseEventClickState, value: 1)
        e.post(tap: .cghidEventTap)
        if isDown { heldButtons.insert(name) } else { heldButtons.remove(name) }
        return true
    }

    /// One wheel notch at a time; positive is down the list (Windows' -120).
    static func scroll(_ notches: Int) {
        if Background.on { Background.front() }
        lock.lock()
        defer { lock.unlock() }
        let e = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1,
                        wheel1: Int32(notches > 0 ? -1 : 1), wheel2: 0, wheel3: 0)
        e?.post(tap: .cghidEventTap)
    }

    /// Eased, slightly bowed pointer path to near the target.
    static func movePath(_ start: (Int, Int), _ end: (Int, Int), jitter: Double = 3.0, most: Int = 40) -> [(Double, Double)] {
        let sx = Double(start.0), sy = Double(start.1)
        let tx = Double(end.0) + Double.random(in: -jitter...jitter)
        let ty = Double(end.1) + Double.random(in: -jitter...jitter)
        let dist = hypot(tx - sx, ty - sy)
        let steps = max(min(8, most), min(most, Int(dist / 18)))
        let bow = Double.random(in: -1...1) * dist * 0.06
        let (nx, ny) = dist > 0 ? (-(ty - sy) / dist, (tx - sx) / dist) : (0.0, 0.0)
        var out = [(Double, Double)]()
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let e = 1 - pow(1 - t, 4) * (1 + 4 * t)       // quick start, long soft landing
            let k = sin(Double.pi * e) * bow
            out.append((sx + (tx - sx) * e + nx * k + Double.random(in: -0.6...0.6),
                        sy + (ty - sy) * e + ny * k + Double.random(in: -0.6...0.6)))
        }
        out[out.count - 1] = (tx, ty)
        return out
    }

    static let GLIDE_S = 0.3                   // pointer travel time

    static func glide(_ x: Int, _ y: Int, settle: Double = MOVE_DELAY_S, travel: Double = GLIDE_S) {
        let path = movePath(cursor(), (x, y), most: 12)
        let step = travel * min(Game.PACE, Game.MOUSE_PACE) / Double(path.count)
        for (i, p) in path.enumerated() {
            let last = i == path.count - 1
            moveTo(pyRound(p.0), pyRound(p.1), settle: last ? settle : step * Double.random(in: 0.8...1.2))
        }
    }

    /// Focus Roblox, glide there, click. Nothing is sent if Roblox won't come forward.
    @discardableResult
    static func click(_ x: Int, _ y: Int, park: Bool = true, settle: Double = MOVE_DELAY_S, travel: Double = GLIDE_S) -> Bool {
        if Roblox.takeForeground() == nil { return false }
        glide(x, y, settle: settle, travel: travel)           // the button needs to see the hover
        if !button("left", true) { return false }
        rest(0.03 * Game.LIMIT)
        button("left", false)
        if park {
            rest(0.1 * Game.LIMIT)
            let c = Game.clientBox(0, 0, 1, 1)                 // off the button, inside Roblox (not the Dock)
            let dy = Int(Double.random(in: 140...200))
            glide(min(max(x + Int.random(in: -40...40), c.l), c.r - 1), y + dy < c.b ? y + dy : max(c.t, y - dy))
        }
        return true
    }

    // MARK: key state (hotkeys and the clip key)

    static func isDown(_ code: CGKeyCode) -> Bool { CGEventSource.keyState(.combinedSessionState, key: code) }
}
