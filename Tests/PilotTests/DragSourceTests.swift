import AppKit
import Testing
@testable import Pilot

/// Regression tests for drags that reached the Drop Stack as a single "/" entry: a drag out of
/// Pilot's own list carried only a `public.url` item, which the drop target ignored, while an
/// earlier build had stored an unreadable drop as "/".
@MainActor
@Suite(.serialized) struct DragSourceTests {
    let folder: URL
    let files: [URL]

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-drag-\(UUID().uuidString)")
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        files = try ["Alpha.pdf", "Beta.jpg", "Gamma.txt"].map { name in
            let url = folder.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            return url.normalizedFileURL
        }
    }

    private func pasteboard(items: [(NSPasteboard.PasteboardType, String)]) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pilot-drag-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map { type, value in
            let item = NSPasteboardItem()
            item.setString(value, forType: type)
            return item
        })
        return pasteboard
    }

    @Test func readsFilesSentOnlyAsPublicURL() {
        let board = pasteboard(items: files.map { (.URL, $0.absoluteString) })
        #expect(FileDropView.fileURLs(from: board).map(\.lastPathComponent) == ["Alpha.pdf", "Beta.jpg", "Gamma.txt"])
    }

    @Test func emptyOrWebURLsYieldNothingAndNeverRoot() {
        let board = pasteboard(items: [(.URL, ""), (.URL, "https://example.com/a.pdf"), (.fileURL, "file:///does/not/exist.txt")])
        #expect(FileDropView.fileURLs(from: board).isEmpty)
    }

    @Test func dropViewAcceptsMultiplePublicURLItems() {
        let stack = DropStack.shared
        stack.clear()
        let view = FileDropView()
        view.onDrop = { stack.add($0); return true }
        #expect(view.registeredDraggedTypes.contains(.URL))
        #expect(view.registeredDraggedTypes.contains(.fileURL))

        let board = pasteboard(items: files.map { (.URL, $0.absoluteString) })
        #expect(view.performDragOperation(FakeDrag(board)))
        #expect(stack.items.map(\.lastPathComponent) == ["Alpha.pdf", "Beta.jpg", "Gamma.txt"])
        stack.clear()
    }

    @Test func pilotDragItemsOfferAFileURL() {
        let provider = NSItemProvider.fileDrag(files[0])
        #expect(provider.registeredTypeIdentifiers.contains("public.file-url"))
        #expect(provider.suggestedName == "Alpha.pdf")
    }

    @Test func stackRejectsRootEmptyAndNonFileURLs() {
        let stack = DropStack.shared
        stack.clear()
        let emptyPath = URL(string: "file:")!
        #expect(emptyPath.normalizedFileURL.path.isEmpty, "an empty path must not turn into the working directory")
        stack.add([URL(fileURLWithPath: "/"), emptyPath, URL(string: "https://example.com/x")!,
                   folder.appendingPathComponent("missing.txt")])
        #expect(stack.items.isEmpty)
        stack.add([files[1]])
        #expect(stack.items == [files[1]])
        stack.clear()
    }

    @Test func savedRootEntryFromOlderBuildIsDroppedOnLaunch() throws {
        let defaults = try #require(UserDefaults(suiteName: "pilot-tests-\(UUID().uuidString)"))
        defaults.set(["/", files[0].path], forKey: "dropStack")
        let stack = DropStack(defaults: defaults)
        #expect(stack.items == [files[0]])
    }
}

private final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(_ pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}

@MainActor
@Suite(.serialized) struct DropStackDestinationTests {
    @Test func emptiesIntoSelectedFolderNotItsParent() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("pilot-dest-\(UUID().uuidString)")
        let target = root.appendingPathComponent("Target")
        let source = fm.temporaryDirectory.appendingPathComponent("pilot-src-\(UUID().uuidString)")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let file = source.appendingPathComponent("stacked.txt")
        try Data("x".utf8).write(to: file)

        let browser = BrowserModel(url: root)
        let pane = browser.activePane
        #expect(browser.dropStackDestination == root.normalizedFileURL)

        pane.selection = [target.normalizedFileURL]
        #expect(browser.dropStackDestination == target.normalizedFileURL)

        let stack = DropStack.shared
        stack.clear()
        stack.add([file])
        browser.emptyDropStack(move: false)
        #expect(stack.items.isEmpty)

        let copied = target.appendingPathComponent("stacked.txt")
        for _ in 0..<100 where !fm.fileExists(atPath: copied.path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(fm.fileExists(atPath: copied.path))
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("stacked.txt").path))
    }

    @Test func fileSelectionKeepsCurrentFolder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("pilot-dest-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("a.txt")
        try Data().write(to: file)
        let browser = BrowserModel(url: root)
        browser.activePane.selection = [file.normalizedFileURL]
        #expect(browser.dropStackDestination == root.normalizedFileURL)
    }
}

@MainActor
@Suite(.serialized) struct ColumnRefreshTests {
    private func makeTree() throws -> (root: URL, sub: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("pilot-cols-\(UUID().uuidString)")
        let sub = root.appendingPathComponent("Target")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        return (root.normalizedFileURL, sub.normalizedFileURL)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<50 where !condition() {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func subfolderColumnPicksUpNewFilesWithoutReload() async throws {
        let (root, sub) = try makeTree()
        let pane = PaneModel(url: root)
        pane.selection = [sub]
        #expect(pane.previewFolder == sub)
        #expect(pane.listing(of: sub).isEmpty)
        let version = pane.columnListingVersion

        try Data().write(to: sub.appendingPathComponent("new.txt"))
        try await waitUntil { pane.columnListingVersion != version }

        #expect(pane.columnListingVersion != version, "watcher did not notice the change")
        #expect(pane.listing(of: sub).map(\.name).contains("new.txt"))
    }

    @Test func droppedFilesShowInTargetColumnAsSoonAsCopied() async throws {
        let (root, sub) = try makeTree()
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-src-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: source)

        let browser = BrowserModel(url: root)
        let pane = browser.activePane
        pane.selection = [sub]
        #expect(pane.listing(of: sub).isEmpty)

        DropStack.shared.clear()
        DropStack.shared.add([source])
        browser.emptyDropStack(move: false)
        try await waitUntil { pane.listing(of: sub).contains { $0.url.lastPathComponent == source.lastPathComponent } }

        #expect(pane.listing(of: sub).map(\.url.lastPathComponent) == [source.lastPathComponent])
    }
}

@MainActor
@Suite(.serialized) struct PasteDestinationTests {
    private func makeTree() throws -> (root: URL, sub: URL, file: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("pilot-paste-\(UUID().uuidString)")
        let sub = root.appendingPathComponent("Inbox")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let file = fm.temporaryDirectory.appendingPathComponent("pilot-paste-src-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        return (root.normalizedFileURL, sub.normalizedFileURL, file)
    }

    @Test func pastesIntoSelectedFolder() async throws {
        let (root, sub, file) = try makeTree()
        let browser = BrowserModel(url: root)
        let pane = browser.activePane
        pane.selection = [sub]
        #expect(browser.pasteDestination(for: [file], in: pane) == sub)

        FileClipboard.shared.write([file], cut: false)
        browser.paste(into: pane)
        let pasted = sub.appendingPathComponent(file.lastPathComponent)
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: pasted.path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(FileManager.default.fileExists(atPath: pasted.path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(file.lastPathComponent).path))
    }

    @Test func pastesIntoShownFolderWithoutFolderSelection() throws {
        let (root, _, file) = try makeTree()
        let browser = BrowserModel(url: root)
        #expect(browser.pasteDestination(for: [file], in: browser.activePane) == root)
    }

    @Test func copiedFolderStillSelectedPastesNextToIt() throws {
        let (root, sub, _) = try makeTree()
        let browser = BrowserModel(url: root)
        let pane = browser.activePane
        pane.selection = [sub]
        #expect(browser.pasteDestination(for: [sub], in: pane) == root)
    }
}
