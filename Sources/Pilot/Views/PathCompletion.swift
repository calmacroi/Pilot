import AppKit
import Observation
import SwiftUI

/// One completion candidate for a typed path.
struct PathSuggestion: Identifiable, Equatable {
    /// The full path in the form the user typed it (keeps a leading `~`).
    let path: String
    let url: URL
    /// True for browsable folders (not packages).
    let isDirectory: Bool

    var id: String { path }
    var name: String { url.lastPathComponent }
}

/// Finds existing paths that complete what the user has typed so far.
enum PathCompleter {
    static let limit = 300

    /// Entries of the typed folder whose names start with the typed last component,
    /// case-insensitively, folders first. Dotfiles appear only when shown or typed explicitly.
    static func suggestions(for text: String, showHidden: Bool) -> [PathSuggestion] {
        guard let slash = text.lastIndex(of: "/") else { return [] }
        let typedFolder = String(text[...slash])
        let prefix = String(text[text.index(after: slash)...]).lowercased()
        let folderPath = (typedFolder as NSString).expandingTildeInPath
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folderPath) else { return [] }

        let includeHidden = showHidden || prefix.hasPrefix(".")
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        let suggestions = names
            .filter { (includeHidden || !$0.hasPrefix(".")) && $0.lowercased().hasPrefix(prefix) }
            .map { name -> PathSuggestion in
                let url = folderURL.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                let browsable = isDirectory.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path)
                return PathSuggestion(path: typedFolder + name, url: url, isDirectory: browsable)
            }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        return Array(suggestions.prefix(limit))
    }

    /// Longest case-insensitive common prefix of the paths, spelled like the first one.
    static func commonPrefix(of paths: [String]) -> String {
        guard var prefix = paths.first else { return "" }
        for path in paths.dropFirst() {
            let shared = zip(prefix, path).prefix { $0.lowercased() == $1.lowercased() }.count
            prefix = String(prefix.prefix(shared))
        }
        return prefix
    }
}

/// State shared between the path field and its suggestion list.
@Observable
final class SuggestionList {
    var items: [PathSuggestion] = []
    /// Row chosen with the arrow keys, if any.
    var highlighted: Int?
    @ObservationIgnored var onPick: (PathSuggestion) -> Void = { _ in }
}

/// Borderless child window that shows suggestions directly below the path field without
/// taking keyboard focus away from it.
final class SuggestionPanel {
    let list = SuggestionList()

    private static let rowHeight: CGFloat = 22
    private static let maxHeight: CGFloat = 280

    // Created on first show: SwiftUI may construct this object during a view update, where
    // building a hosting view would re-enter the view graph and crash.
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = FirstMouseHostingView(rootView: SuggestionListView(list: list))
        return panel
    }()
    private var hasPanel = false
    private weak var field: NSView?
    private var windowObservers: [NSObjectProtocol] = []

    /// Shows the list under `field`, or above it when the screen has no room below; hides it when empty.
    /// Follows the window when it moves, resizes or enters full screen.
    func show(below field: NSView) {
        guard let window = field.window, !list.items.isEmpty else {
            hide()
            return
        }
        self.field = field
        let fieldRect = window.convertToScreen(field.convert(field.bounds, to: nil))
        let screen = NSScreen.screens.first { $0.frame.intersects(fieldRect) } ?? window.screen
        let desiredHeight = min(Self.maxHeight, CGFloat(list.items.count) * Self.rowHeight + 10)
        let frame = Self.frame(
            for: fieldRect,
            within: screen?.visibleFrame ?? .infinite,
            desiredHeight: desiredHeight,
            minWidth: 320
        )
        hasPanel = true
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
            observe(window)
        }
        panel.setFrame(frame, display: true)
        panel.orderFront(nil)
    }

    func hide() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        guard hasPanel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// Where the list goes: below the field when it fits on screen, otherwise on whichever side has
    /// more room, shrunk to fit that space.
    static func frame(for field: CGRect, within screen: CGRect, desiredHeight: CGFloat, minWidth: CGFloat, gap: CGFloat = 3) -> CGRect {
        let spaceBelow = field.minY - screen.minY - gap
        let spaceAbove = screen.maxY - field.maxY - gap
        let width = max(field.width, minWidth)
        if spaceBelow >= desiredHeight || spaceBelow >= spaceAbove {
            let height = max(0, min(desiredHeight, spaceBelow))
            return CGRect(x: field.minX, y: field.minY - gap - height, width: width, height: height)
        }
        let height = max(0, min(desiredHeight, spaceAbove))
        return CGRect(x: field.minX, y: field.maxY + gap, width: width, height: height)
    }

    private func observe(_ window: NSWindow) {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        let names: [Notification.Name] = [
            NSWindow.didMoveNotification, NSWindow.didResizeNotification,
            NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
        ]
        windowObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                guard let self, let field = self.field else { return }
                self.show(below: field)
            }
        }
    }
}

/// Lets a click on a suggestion register even though the panel never becomes key.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SuggestionListView: View {
    let list: SuggestionList
    @State private var hovered: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(list.items.enumerated()), id: \.element.id) { index, suggestion in
                        let isHighlighted = index == list.highlighted
                        HStack(spacing: 6) {
                            Image(nsImage: IconCache.icon(for: suggestion.url))
                                .resizable()
                                .frame(width: 14, height: 14)
                            Text(suggestion.name + (suggestion.isDirectory ? "/" : ""))
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .foregroundStyle(isHighlighted ? Color.white : Color.primary)
                        .background(
                            RoundedRectangle(cornerRadius: 4).fill(
                                isHighlighted ? Color.accentColor
                                    : hovered == suggestion.id ? Color.primary.opacity(0.08) : .clear
                            )
                        )
                        .contentShape(Rectangle())
                        .onHover { hovered = $0 ? suggestion.id : nil }
                        .onTapGesture { list.onPick(suggestion) }
                        .id(suggestion.id)
                    }
                }
                .padding(5)
            }
            .onChange(of: list.highlighted) { _, index in
                guard let index, list.items.indices.contains(index) else { return }
                proxy.scrollTo(list.items[index].id)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
    }
}

/// Plain AppKit text field so arrow keys, Tab, Return and Esc can drive the suggestion list.
struct PathTextField: NSViewRepresentable {
    enum Command { case up, down, tab, submit, cancel }

    @Binding var text: String
    let panel: SuggestionPanel
    let onCommand: (Command) -> Bool
    let onEndEditing: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
            Self.moveCursorToEnd(of: field)
            panel.show(below: field)
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
            Self.moveCursorToEnd(of: field)
        }
        DispatchQueue.main.async { panel.show(below: field) }
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.parent.panel.hide()
    }

    private static func moveCursorToEnd(of field: NSTextField) {
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PathTextField

        init(parent: PathTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.onCommand(.up)
            case #selector(NSResponder.moveDown(_:)): parent.onCommand(.down)
            case #selector(NSResponder.insertTab(_:)): parent.onCommand(.tab)
            case #selector(NSResponder.insertNewline(_:)): parent.onCommand(.submit)
            case #selector(NSResponder.cancelOperation(_:)): parent.onCommand(.cancel)
            default: false
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.onEndEditing()
        }
    }
}
