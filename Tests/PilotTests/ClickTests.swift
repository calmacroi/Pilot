import AppKit
import SwiftUI
import XCTest
@testable import Pilot

/// Clicks real rows in a real window and checks that the pane reacts.
///
/// Uses XCTest because it runs tests as plain functions on the main thread; handling events inside
/// a Swift Testing test stops the main loop the test itself is waiting on.
@MainActor
final class ClickTests: XCTestCase {
    static func makeTree(folders: Int, filesInEach: Int) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("pilot-click-\(UUID().uuidString)")
        for index in 0..<folders {
            let folder = root.appendingPathComponent(String(format: "Folder %02d", index))
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in 0..<filesInEach {
                fm.createFile(atPath: folder.appendingPathComponent("file \(file).txt").path, contents: Data())
            }
        }
        return root.normalizedFileURL
    }

    /// Clicks only reach windows of an app that has finished launching.
    static let prepareApp: Void = {
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
    }()

    static func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.005), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    static func tables(in view: NSView) -> [NSTableView] {
        (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
    }

    static func show<V: View>(_ view: V, size: NSSize = NSSize(width: 1100, height: 600)) -> NSWindow {
        _ = prepareApp
        let window = ActiveWindow(contentRect: NSRect(origin: NSPoint(x: 50, y: 50), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(AppSettings.shared))
        window.orderFrontRegardless()
        pump(0.5)
        return window
    }

    static func click(row: Int, x: CGFloat, in table: NSTableView, count: Int = 1) {
        let window = table.window!
        let rect = table.rect(ofRow: row)
        let point = table.convert(NSPoint(x: x, y: rect.midY), to: nil)
        func event(_ type: NSEvent.EventType, _ clicks: Int) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        for number in 1...count {
            NSApp.postEvent(event(.leftMouseUp, number), atStart: false)
            NSApp.sendEvent(event(.leftMouseDown, number))
        }
    }

    func testColumnClickOpensFolder() throws {
        for x in [15.0, 40, 120, 215] { try columnClickOpensFolder(x: x) }
    }

    private func columnClickOpensFolder(x: Double) throws {
        let root = try Self.makeTree(folders: 12, filesInEach: 5)
        let browser = BrowserModel(url: root)
        let tab = browser.selectedTab
        tab.left.viewMode = .columns
        let window = Self.show(TabContentView(tab: tab, browser: browser))
        defer { window.close() }
        let table = try XCTUnwrap(Self.tables(in: window.contentView!).first)
        XCTAssert(table.frame.width <= 231, "the list must fit its column")
        var misses: [Int] = []
        for row in [3, 7, 1, 9, 5, 2] {
            Self.click(row: row, x: x, in: table)
            Self.pump(0.15)
            if pane(tab).previewFolder?.lastPathComponent != String(format: "Folder %02d", row) { misses.append(row) }
        }
        XCTAssert(misses.isEmpty, "clicks at x=\(x) ignored for rows \(misses)")
    }

    private func pane(_ tab: TabModel) -> PaneModel { tab.left }

    func testListClickSelectsAndDoubleClickOpens() throws {
        for x in [20.0, 60, 250] { try listClickSelectsAndDoubleClickOpens(x: x) }
    }

    private func listClickSelectsAndDoubleClickOpens(x: Double) throws {
        let root = try Self.makeTree(folders: 12, filesInEach: 5)
        let browser = BrowserModel(url: root)
        let tab = browser.selectedTab
        tab.left.viewMode = .list
        let window = Self.show(TabContentView(tab: tab, browser: browser))
        defer { window.close() }
        let table = try XCTUnwrap(Self.tables(in: window.contentView!).first)
        for row in [4, 0, 9] {
            Self.click(row: row, x: x, in: table)
            Self.pump(0.05)
            XCTAssert(tab.left.selectedItems.map(\.name) == [String(format: "Folder %02d", row)])
        }
        Self.click(row: 6, x: x, in: table, count: 2)
        Self.pump(0.1)
        XCTAssert(tab.left.url.lastPathComponent == "Folder 06")
        XCTAssert(table.numberOfRows == 5)
    }

    func testClicksDeeperColumnsAndBackAgain() throws {
        let root = try Self.makeTree(folders: 3, filesInEach: 2)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Folder 01/Inner/Core"), withIntermediateDirectories: true)
        let browser = BrowserModel(url: root)
        let tab = browser.selectedTab
        tab.left.viewMode = .columns
        let window = Self.show(TabContentView(tab: tab, browser: browser))
        defer { window.close() }
        let columns = { Self.tables(in: window.contentView!).sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x } }

        Self.click(row: 1, x: 40, in: columns()[0]); Self.pump(0.3)
        XCTAssert(columns().count == 2)
        Self.click(row: 0, x: 40, in: columns()[1]); Self.pump(0.3)
        XCTAssert(tab.left.previewFolder?.lastPathComponent == "Inner")
        XCTAssert(columns().count == 3)
        // The highlighted folder of a parent column takes one back to it.
        Self.click(row: 1, x: 40, in: columns()[0]); Self.pump(0.3)
        XCTAssert(tab.left.url == root && tab.left.previewFolder?.lastPathComponent == "Folder 01")
        XCTAssert(columns().count == 2)
        Self.click(row: 2, x: 40, in: columns()[0]); Self.pump(0.3)
        XCTAssert(tab.left.previewFolder?.lastPathComponent == "Folder 02")
    }

    func testSidebarFolderBecomesFirstColumn() throws {
        let root = try Self.makeTree(folders: 3, filesInEach: 2)
        defer { try? FileManager.default.removeItem(at: root) }
        let inner = root.appendingPathComponent("Folder 01").normalizedFileURL
        let store = SidebarStore.shared
        let favorites = store.favorites
        favorites.forEach(store.removeFavorite)
        store.addFavorite(inner)
        defer { store.removeFavorite(inner); favorites.forEach(store.addFavorite) }

        let browser = BrowserModel(url: root)
        let pane = browser.activePane
        pane.viewMode = .columns
        let window = Self.show(HStack(spacing: 0) {
            SidebarView(browser: browser).frame(width: 220)
            TabContentView(tab: browser.selectedTab, browser: browser)
        })
        defer { window.close() }
        let tables = { Self.tables(in: window.contentView!).sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x } }
        func clickFavorite() { Self.click(row: 1, x: 90, in: tables()[0]); Self.pump(0.4) }

        clickFavorite()
        XCTAssertEqual(pane.columnFolders, [inner], "a folder below the first column")
        XCTAssertEqual(tables().count, 2)

        pane.openAsRoot(root)
        pane.navigate(to: inner, recordHistory: false)
        pane.selection = [inner.appendingPathComponent("file 0.txt").normalizedFileURL]
        Self.pump(0.3)
        XCTAssertEqual(pane.columnFolders, [root, inner])
        clickFavorite()
        XCTAssertEqual(pane.columnFolders, [inner], "the folder that is open already")
        XCTAssertTrue(pane.selection.isEmpty)
        XCTAssertEqual(tables().count, 2)
    }

    func testClickingAPaneMakesItActive() throws {
        let root = try Self.makeTree(folders: 4, filesInEach: 1)
        let browser = BrowserModel(url: root)
        let tab = browser.selectedTab
        tab.left.viewMode = .list
        tab.toggleDualPane()
        tab.right?.viewMode = .list
        let window = Self.show(TabContentView(tab: tab, browser: browser))
        defer { window.close() }
        let tables = Self.tables(in: window.contentView!).sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }
        XCTAssert(tables.count == 2)
        Self.click(row: 1, x: 60, in: tables[1]); Self.pump(0.1)
        XCTAssert(tab.activeSide == .right)
        XCTAssert(tab.right?.selection.count == 1 && tab.left.selection.isEmpty)
        Self.click(row: 2, x: 60, in: tables[0]); Self.pump(0.1)
        XCTAssert(tab.activeSide == .left)
    }

    func testDragsAllSelectedRowsAndDropsOntoFolders() throws {
        let root = try Self.makeTree(folders: 2, filesInEach: 0)
        for name in ["a.txt", "b.txt"] { FileManager.default.createFile(atPath: root.path + "/" + name, contents: Data()) }
        let browser = BrowserModel(url: root)
        let tab = browser.selectedTab
        tab.left.viewMode = .list
        let window = Self.show(TabContentView(tab: tab, browser: browser))
        defer { window.close() }
        let table = try XCTUnwrap(Self.tables(in: window.contentView!).first)
        let source = try XCTUnwrap(table.dataSource)

        let board = NSPasteboard(name: .init("pilot-rows-\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects([2, 3].compactMap { source.tableView?(table, pasteboardWriterForRow: $0) })
        XCTAssert(DragPasteboard.urls(from: board).map(\.lastPathComponent) == ["a.txt", "b.txt"])

        let drag = FakeRowDrag(board)
        XCTAssert(source.tableView?(table, validateDrop: drag, proposedRow: 0, proposedDropOperation: .on) == .move)
        XCTAssert(source.tableView?(table, validateDrop: drag, proposedRow: -1, proposedDropOperation: .on) == [], "already there")
        drag.draggingSourceOperationMask = .copy
        XCTAssert(source.tableView?(table, validateDrop: drag, proposedRow: 0, proposedDropOperation: .on) == .copy)

        drag.draggingSourceOperationMask = [.copy, .move]
        XCTAssert(source.tableView?(table, acceptDrop: drag, row: 0, dropOperation: .on) == true)
        for _ in 0..<100 where tab.left.items.count != 2 { Self.pump(0.02) }
        Self.pump(0.1)
        XCTAssert(FileManager.default.fileExists(atPath: root.path + "/Folder 00/a.txt"))
        XCTAssert(!FileManager.default.fileExists(atPath: root.path + "/a.txt"))
        XCTAssert(table.numberOfRows == 2)
    }

    /// Opening a folder must feel instant even when it is large.
    func testLargeFolderOpensQuickly() throws {
        let root = try Self.makeTree(folders: 1, filesInEach: 5000)
        let start = Date()
        let pane = PaneModel(url: root.appendingPathComponent("Folder 00"))
        let seconds = Date().timeIntervalSince(start)
        XCTAssert(pane.items.count == 5000)
        XCTAssert(seconds < 1, "took \(seconds) s")
        print("5000 files listed in \(Int(seconds * 1000)) ms")
    }
}

/// Counts as active without taking the keyboard from whoever is using the Mac. In an inactive
/// window the first click would only activate it.
private final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

class FakeRowDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(_ pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation = [.copy, .move]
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
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
