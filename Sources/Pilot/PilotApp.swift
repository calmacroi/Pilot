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
