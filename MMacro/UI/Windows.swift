import AppKit
import SwiftUI

/// Click-through notice over Roblox that never takes focus (app.py's Toast).
final class Toast {
    static let shared = Toast()

    private var panel: NSPanel?
    private var host: NSHostingView<ToastView>?
    private var hideWork: DispatchWorkItem?

    struct ToastView: View {
        let text: String
        let colour: Color

        var body: some View {
            Text(text)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(colour)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 720)
                .padding(.horizontal, 22)
                .padding(.vertical, 11)
                .modifier(ToastBackground())
                .padding(6)
        }
    }

    struct ToastBackground: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                content
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .background(Theme.Sunk.opacity(0.85), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.Edge))
            }
        }
    }

    /// Must run on the main thread.
    func show(_ text: String, colour: NSColor = Theme.text, ms: Int = 2200) {
        let view = ToastView(text: text, colour: Color(nsColor: colour))
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 60),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .screenSaver
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let h = NSHostingView(rootView: view)
            p.contentView = h
            panel = p
            host = h
        } else {
            host?.rootView = view
        }
        guard let p = panel, let h = host else { return }
        let size = h.fittingSize
        // over the Roblox client's top middle, else the main screen's
        let primary = NSScreen.screens.first?.frame.height ?? 0
        var x = (NSScreen.main?.frame.midX ?? 600) - size.width / 2
        var top = (NSScreen.main?.frame.maxY ?? 800) - 40
        if let w = Roblox.findWindow() {
            let c = Roblox.clientRect(w)
            x = CGFloat(c.x) + (CGFloat(c.w) - size.width) / 2
            top = primary - CGFloat(c.y) - 40
        }
        p.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: work)
    }
}

/// Message boxes, always over Roblox.
enum Alerts {
    private static func run(_ style: NSAlert.Style, _ title: String, _ text: String, buttons: [String]) -> NSApplication.ModalResponse {
        let a = NSAlert()
        a.alertStyle = style
        a.messageText = title
        a.informativeText = text
        for b in buttons { a.addButton(withTitle: b) }
        NSApp.activate()
        a.window.level = .floating
        return a.runModal()
    }

    static func info(_ title: String, _ text: String) {
        let go = { _ = run(.informational, title, text, buttons: ["OK"]) }
        if Thread.isMainThread { go() } else { DispatchQueue.main.async(execute: go) }
    }

    static func warn(_ title: String, _ text: String) {
        let go = { _ = run(.warning, title, text, buttons: ["OK"]) }
        if Thread.isMainThread { go() } else { DispatchQueue.main.async(execute: go) }
    }

    /// A question whose Yes stays locked for 3 seconds, so the warning gets read. Main thread only.
    static func sure(_ title: String, _ text: String, yes: String = "Yes", no: String = "No") -> Bool {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = text
        let go = a.addButton(withTitle: "\(yes) (3)")
        a.addButton(withTitle: no)
        go.isEnabled = false
        var left = 3
        let timer = Timer(timeInterval: 1, repeats: true) { t in
            left -= 1
            go.title = left > 0 ? "\(yes) (\(left))" : yes
            if left <= 0 {
                go.isEnabled = true
                t.invalidate()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        NSApp.activate()
        a.window.level = .floating
        defer { timer.invalidate() }
        return a.runModal() == .alertFirstButtonReturn
    }

    /// Main thread only.
    static func confirm(_ title: String, _ text: String, yes: String = "Yes", no: String = "No",
                        style: NSAlert.Style = .warning) -> Bool {
        run(style, title, text, buttons: [yes, no]) == .alertFirstButtonReturn
    }
}

/// A banner while the Calibrator waits for a click.
final class Banner {
    static let shared = Banner()
    private var panel: NSPanel?

    func show(_ text: String) {
        let view = Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.Bg)
            .padding(.horizontal, 26)
            .padding(.vertical, 12)
            .background(Theme.Accent, in: Capsule())
            .padding(4)
        let h = NSHostingView(rootView: view)
        let p = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .screenSaver
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = h
        let size = h.fittingSize
        let screen = NSScreen.main?.frame ?? .zero
        p.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.maxY - 70 - size.height, width: size.width,
                          height: size.height), display: true)
        p.orderFrontRegardless()
        panel = p
    }

    func hide() { panel?.orderOut(nil) }
}
