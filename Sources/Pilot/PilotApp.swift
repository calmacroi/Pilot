import AppKit
import SwiftUI

@main
struct PilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup(id: "browser") {
            BrowserWindow()
                .environment(settings)
        }
        .defaultSize(width: 1100, height: 680)
        .commands {
            PilotCommands(settings: settings)
        }

        Window("Pilot Help", id: HelpView.windowID) {
            HelpView()
        }
        .defaultSize(width: 860, height: 620)

        Settings {
            SettingsView()
                .environment(settings)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Pilot draws its own tabs; native window tabs would add a second tab bar.
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        RemoteEditor.removeOldFiles()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = TransferQueue.shared.activeJobs.count
        guard running > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running == 1 ? "A transfer is still running" : "\(running) transfers are still running"
        alert.informativeText = "Quitting stops them. Files that weren't finished are left out."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        RemoteSessions.shared.disconnectAll()
    }
}

struct BrowserFocusedValueKey: FocusedValueKey {
    typealias Value = BrowserModel
}

extension FocusedValues {
    /// The browser model of the key window.
    var browser: BrowserModel? {
        get { self[BrowserFocusedValueKey.self] }
        set { self[BrowserFocusedValueKey.self] = newValue }
    }
}
