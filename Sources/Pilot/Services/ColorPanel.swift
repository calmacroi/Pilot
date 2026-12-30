import AppKit

/// Lets the user choose any color in the system's color window.
@MainActor
final class ColorPanel: NSObject {
    static let shared = ColorPanel()

    private var onPick: ((NSColor) -> Void)?

    /// Shows the color window. `onPick` runs once, when the user confirms the color, and not while
    /// they are still trying out colors.
    func pick(title: String, initial: NSColor?, onPick: @escaping (NSColor) -> Void) {
        self.onPick = onPick
        let panel = NSColorPanel.shared
        panel.title = title
        panel.showsAlpha = false
        panel.isContinuous = true
        if let initial { panel.color = initial }
        if panel.accessoryView == nil { panel.accessoryView = makeAccessory() }
        panel.makeKeyAndOrderFront(nil)
    }

    @objc func confirm() {
        let panel = NSColorPanel.shared
        let action = onPick
        onPick = nil
        panel.orderOut(nil)
        action?(panel.color)
    }

    private func makeAccessory() -> NSView {
        let button = NSButton(title: "Use This Color", target: self, action: #selector(confirm))
        button.keyEquivalent = "\r"
        button.sizeToFit()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: button.frame.height + 16))
        button.setFrameOrigin(NSPoint(x: (view.frame.width - button.frame.width) / 2, y: 8))
        button.autoresizingMask = [.minXMargin, .maxXMargin]
        view.addSubview(button)
        return view
    }
}
