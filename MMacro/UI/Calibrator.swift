import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Records the next left click anywhere (it still reaches Roblox). Esc cancels.
final class ClickCapture {
    static let shared = ClickCapture()
    private var monitors = [Any]()
    private var hidden = [NSWindow]()
    private var done: (((Int, Int)?) -> Void)?

    func start(_ prompt: String, done: @escaping ((Int, Int)?) -> Void) {
        finish(nil)
        self.done = done
        hidden = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) }
        for w in hidden { w.orderOut(nil) }
        Banner.shared.show(prompt)
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            let p = NSEvent.mouseLocation                       // bottom-left of the main screen
            let primary = NSScreen.screens.first?.frame.height ?? 0
            self?.finish((Int(p.x.rounded()), Int((primary - p.y).rounded())))
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if Int(e.keyCode) == kVK_Escape { self?.finish(nil) }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if Int(e.keyCode) == kVK_Escape { self?.finish(nil); return nil }
            return e
        }) { monitors.append(m) }
    }

    private func finish(_ point: (Int, Int)?) {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        Banner.shared.hide()
        let windows = hidden
        hidden = []
        for w in windows { w.makeKeyAndOrderFront(nil) }
        if let d = done {
            done = nil
            d(point)
        }
    }
}

/// Button calibrator. Set records your next click, which still reaches Roblox (app.py's Calibrate).
struct CalibratorView: View {
    let only: [(String, String)]?
    @EnvironmentObject var macro: Macro
    @Environment(\.dismiss) private var dismiss
    @State private var refresh = 0
    @State private var open = Set<String>()

    private var sections: [(String?, [(String, String)])] {
        if let o = only { return [(nil, o)] }
        return [("Items (Auto SC + BR)", Game.POINTS), ("Fishing", Game.FISH_POINTS),
                ("Merchant collection", Game.MERCHANT_POINTS), ("Daily rewards", Game.DAILY_POINTS)]
    }

    private var allPoints: [(String, String)] { sections.flatMap { $0.1 } }

    var body: some View {
        let stored = Game.loadPoints()
        let left = allPoints.filter { stored[$0.0] == nil && Game.BUILT_IN[$0.0] == nil }.count
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Buttons").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.Text)
                Text("Only use Set if a click misses").font(.system(size: 12)).foregroundStyle(Theme.Dim)
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { pair in
                        section(pair.element.0, pair.element.1, stored)
                    }
                }
            }
            Button {
                if only == nil { macro.setPhase("calibrated buttons saved", Theme.good) }
                dismiss()
            } label: {
                Text(left == 0 ? "Done" : "Done  (\(left) still to set)").frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .glassButton(prominent: true)
            .tint(Theme.Accent)
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 480, height: only == nil ? 560 : CGFloat(220 + 52 * (only?.count ?? 0)))
        .id(refresh)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func section(_ heading: String?, _ group: [(String, String)], _ stored: [String: (Double, Double)]) -> some View {
        let names = group.map { $0.0 }
        let n = names.filter { stored[$0] != nil }.count
        VStack(alignment: .leading, spacing: 0) {
            if let h = heading {
                Button {
                    if open.contains(h) { open.remove(h) } else { open.insert(h) }
                } label: {
                    HStack {
                        Image(systemName: open.contains(h) ? "chevron.down" : "chevron.right").foregroundStyle(Theme.Dim)
                        Text(h).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Text)
                        Spacer()
                        Text(n > 0 ? "\(n) set" : (names.allSatisfy({ Game.BUILT_IN[$0] != nil }) ? "all auto" : "not set"))
                            .font(.system(size: 11)).foregroundStyle(n > 0 ? Theme.Good : Theme.Dim)
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
            if heading == nil || open.contains(heading!) {
                ForEach(Array(group.enumerated()), id: \.offset) { pair in
                    if pair.offset > 0 { Rule() }
                    row(pair.element.0, pair.element.1, stored[pair.element.0] != nil)
                }
                .padding(.bottom, 4)
            }
        }
        .glassCard(radius: 14)
    }

    private func row(_ name: String, _ what: String, _ done: Bool) -> some View {
        let builtIn = Game.BUILT_IN[name] != nil
        return HStack(spacing: 8) {
            Text(done ? "set" : builtIn ? "auto" : "not set")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(done ? Theme.Good : Theme.Dim)
                .frame(width: 42, alignment: .leading)
            Text(what).font(.system(size: 12)).foregroundStyle(Theme.Text)
            Spacer()
            if done && builtIn {
                Button("Reset") {
                    Game.forgetPoint(name)
                    refresh += 1
                }
                .controlSize(.small)
                .glassButton()
            }
            Button("Test") {
                if let at = Game.pointAt(name) { runInBackground { Input.glide(at.0, at.1) } }
            }
            .controlSize(.small)
            .glassButton()
            Button(done ? "Redo" : "Set") { capture(name, what) }
                .controlSize(.small)
                .glassButton(prominent: true)
                .tint(Theme.Accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func capture(_ name: String, _ what: String) {
        ClickCapture.shared.start("Click \(what)      (Esc to cancel)") { point in
            if let p = point { Game.savePoint(name, Game.toFraction(p.0, p.1)) }
            refresh += 1
        }
    }
}
