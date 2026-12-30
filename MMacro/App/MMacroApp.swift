import AppKit
import SwiftUI

extension Macro {
    /// The one macro; the window and the app delegate share it.
    static let shared = Macro()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // One MMacro at a time: two would share Roblox's logs and the settings.
        if let id = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let other = others.first {
                _ = other.activate(options: [.activateAllWindows])
                let a = NSAlert()
                a.messageText = Macro.TITLE
                a.informativeText = "MMacro is already open."
                a.runModal()
                exit(0)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Paths.ensureAppDir()
        Log.note("app", "opened: \(Macro.shared.deviceLine())")
        if !Input.trusted { Input.askTrust() }
        if !ScreenCapture.allowed { ScreenCapture.ask() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting stops a run first, then gives Roblox its real merchant animations back.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let macro = Macro.shared
        if macro.running {
            macro.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                macro.shutdown()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        macro.shutdown()
        return .terminateNow
    }
}

@main
struct MMacroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var macro = Macro.shared

    var body: some Scene {
        WindowGroup(Macro.TITLE, id: "main") {
            ContentView()
                .environmentObject(macro)
                .environmentObject(macro.prefs)
                .frame(minWidth: 700, idealWidth: 860, minHeight: 560, idealHeight: 760)
        }
        .defaultSize(width: 860, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .windowArrangement) {
                OpenStatsButton()
            }
            CommandGroup(after: .appInfo) {
                Button("Open MMacro Folder") { macro.openAppFolder() }
                Button("Open Clips") { macro.openClips() }
            }
        }

        Window(Macro.TITLE + " stats", id: "stats") {
            StatsView().environmentObject(macro)
        }
        .defaultSize(width: 560, height: 640)
    }
}

/// Window menu: Stats.
struct OpenStatsButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View { Button("Stats") { openWindow(id: "stats") }.keyboardShortcut("s", modifiers: [.command, .shift]) }
}
