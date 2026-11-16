import AppKit
import SwiftUI
import Testing
@testable import Pilot

/// Stands in for AppKit's dragging session so drops can be performed in tests.
private final class FakeDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }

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
@Suite(.serialized) struct DropStackDropTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func makeFiles(_ names: [String]) throws -> [URL] {
        try names.map { name in
            let url = folder.appendingPathComponent(name)
            try Data().write(to: url)
            return url.normalizedFileURL
        }
    }

    /// Finder puts one pasteboard item per file whose file URL is a `file:///.file/id=…` reference.
    private func finderPasteboard(for urls: [URL]) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pilot-test-\(UUID().uuidString)"))
        pasteboard.clearContents()
        let items = urls.map { url -> NSPasteboardItem in
            let reference = NSURL(fileURLWithPath: url.path)
                .perform(#selector(NSURL.fileReferenceURL))?.takeUnretainedValue() as? NSURL
            let item = NSPasteboardItem()
            item.setString(reference?.absoluteString ?? url.absoluteString, forType: .fileURL)
            return item
        }
        pasteboard.writeObjects(items)
        return pasteboard
    }

    private func freshStack() -> DropStack {
        let stack = DropStack.shared
        stack.clear()
        return stack
    }

    @Test func pasteboardWithFinderReferencesYieldsAllRealPaths() throws {
        let files = try makeFiles(["Report A.pdf", "photo-b.jpg", "notes.txt"])
        let pasteboard = finderPasteboard(for: files)
        #expect(pasteboard.string(forType: .fileURL)?.contains(".file/id=") == true)

        let urls = FileDropView.fileURLs(from: pasteboard)
        #expect(urls.map(\.lastPathComponent) == ["Report A.pdf", "photo-b.jpg", "notes.txt"])
        #expect(urls.allSatisfy { !$0.path.contains(".file/id=") })
    }

    @Test func droppingSeveralFilesAtOnceAddsThemAll() throws {
        let stack = freshStack()
        let files = try makeFiles(["one.txt", "two.txt", "three.txt"])
        let view = FileDropView()
        view.onDrop = { stack.add($0); return true }

        let info = FakeDraggingInfo(pasteboard: finderPasteboard(for: files))
        #expect(view.draggingEntered(info) == .copy)
        #expect(view.performDragOperation(info))
        #expect(stack.items.map(\.lastPathComponent) == ["one.txt", "two.txt", "three.txt"])
    }

    @Test func secondAndThirdDropsAreAddedAndDuplicatesIgnored() throws {
        let stack = freshStack()
        let files = try makeFiles(["first.txt", "second.txt", "third.txt"])
        let view = FileDropView()
        view.onDrop = { stack.add($0); return true }

        for file in files {
            #expect(view.performDragOperation(FakeDraggingInfo(pasteboard: finderPasteboard(for: [file]))))
        }
        #expect(view.performDragOperation(FakeDraggingInfo(pasteboard: finderPasteboard(for: [files[0]]))))
        #expect(stack.items.map(\.lastPathComponent) == ["first.txt", "second.txt", "third.txt"])
    }

    @Test func rejectsDragsWithoutFiles() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pilot-test-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString("just text", forType: .string)
        let view = FileDropView()
        var called = false
        view.onDrop = { _ in called = true; return true }
        let info = FakeDraggingInfo(pasteboard: pasteboard)
        #expect(view.draggingEntered(info) == [])
        #expect(!view.performDragOperation(info))
        #expect(!called)
    }

    /// In a real window, the view AppKit picks as drop destination (the first view registered for
    /// file URLs from the hit view upwards) must be the drop target, both when the stack is empty
    /// and when its scrolling list is showing.
    @Test(arguments: [0, 3])
    func windowRoutesFileDragsToTheDropTarget(existingItems: Int) throws {
        let stack = freshStack()
        stack.add(try makeFiles((0..<existingItems).map { "existing-\($0).txt" }))

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: DropStackView(browser: BrowserModel()).frame(width: 240))
        window.contentView = host
        host.frame = window.contentLayoutRect
        host.layoutSubtreeIfNeeded()

        let dropView = try #require(Self.findDropView(in: host))
        #expect(dropView.frame.height > 40)

        let probes = [0.2, 0.5, 0.85].map { fraction in
            dropView.convert(NSPoint(x: dropView.bounds.midX, y: dropView.bounds.height * fraction), to: nil)
        }
        for point in probes {
            let hit = try #require(window.contentView?.hitTest(window.contentView!.convert(point, from: nil)))
            var candidate: NSView? = hit
            while let view = candidate, !view.registeredDraggedTypes.contains(.fileURL) {
                candidate = view.superview
            }
            #expect(candidate === dropView, "drop at \(point) would go to \(String(describing: candidate)) (hit \(hit))")
        }

        let added = try makeFiles(["dragged-1.pdf", "dragged-2.pdf"])
        #expect(dropView.performDragOperation(FakeDraggingInfo(pasteboard: finderPasteboard(for: added))))
        #expect(stack.items.count == existingItems + 2)
        #expect(Array(stack.items.suffix(2)).map(\.lastPathComponent) == ["dragged-1.pdf", "dragged-2.pdf"])
        stack.clear()
    }

    private static func findDropView(in view: NSView) -> FileDropView? {
        if let drop = view as? FileDropView { return drop }
        for subview in view.subviews {
            if let found = findDropView(in: subview) { return found }
        }
        return nil
    }
}
