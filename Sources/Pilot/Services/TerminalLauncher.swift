import AppKit

/// Opens folders in the user's terminal app of choice.
enum TerminalLauncher {
    struct App: Identifiable, Hashable {
        let name: String
        let bundleID: String
        var id: String { bundleID }
    }

    static let knownApps = [
        App(name: "Terminal", bundleID: "com.apple.Terminal"),
        App(name: "iTerm", bundleID: "com.googlecode.iterm2"),
        App(name: "Ghostty", bundleID: "com.mitchellh.ghostty"),
        App(name: "Warp", bundleID: "dev.warp.Warp-Stable"),
        App(name: "kitty", bundleID: "net.kovidgoyal.kitty"),
        App(name: "Alacritty", bundleID: "org.alacritty"),
        App(name: "WezTerm", bundleID: "com.github.wez.wezterm"),
    ]

    /// Terminal apps installed on this Mac.
    static var installedApps: [App] {
        knownApps.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }

    /// Opens a new terminal window in `folder`, falling back to Terminal.app.
    static func open(_ folder: URL, bundleID: String) {
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        guard let appURL else { return }
        NSWorkspace.shared.open([folder], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }
}
