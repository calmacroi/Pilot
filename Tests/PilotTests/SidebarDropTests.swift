import AppKit
import SwiftUI
import XCTest
@testable import Pilot

/// Drags files over the sidebar of a real window, delivered to the view AppKit would pick.
@MainActor
final class SidebarDropTests: XCTestCase {
    private final class Drag: FakeRowDrag {
        var location = NSPoint.zero
        weak var window: NSWindow?
        override var draggingLocation: NSPoint { location }
        override var draggingDestinationWindow: NSWindow? { window }
    }

    private var root: URL!
    private var favorites: [URL] = []
    private let store = SidebarStore.shared

    override func setUp() async throws {
        favorites = store.favorites
        root = try ClickTests.makeTree(folders: 4, filesInEach: 1)
        favorites.forEach(store.removeFavorite)
        for index in 0..<3 { store.addFavorite(folder(index)) }
    }

    override func tearDown() async throws {
        store.favorites.forEach(store.removeFavorite)
        favorites.forEach(store.addFavorite)
        try FileManager.default.removeItem(at: root)
    }

    private func folder(_ index: Int) -> URL { root.appendingPathComponent(String(format: "Folder %02d", index)).normalizedFileURL }
    private var names: [String] { store.favorites.map(\.lastPathComponent) }

    private func drop(_ urls: [URL], in window: NSWindow, at point: NSPoint) {
        let board = NSPasteboard(name: .init("pilot-side-\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects(urls.map { $0 as NSURL })
        let drag = Drag(board)
        drag.window = window
        drag.location = point
        var target = window.contentView?.hitTest(window.contentView!.superview!.convert(point, from: nil))
        while let view = target {
            if !view.registeredDraggedTypes.isEmpty, view.draggingEntered(drag) != [] || view.draggingUpdated(drag) != [] {
                _ = view.draggingUpdated(drag)
                if view.prepareForDragOperation(drag) { _ = view.performDragOperation(drag); view.concludeDragOperation(drag) }
                break
            }
            target = view.superview
        }
        ClickTests.pump(0.25)
    }

    func testDroppingAnywhereInFavoritesAddsEntriesAndLeavesFilesAlone() throws {
        let browser = BrowserModel(url: root)
        let window = ClickTests.show(SidebarView(browser: browser), size: NSSize(width: 240, height: 700))
        defer { window.close() }
        let table = try XCTUnwrap(ClickTests.tables(in: window.contentView!).first)
        func point(row: Int, _ fraction: CGFloat) -> NSPoint {
            let rect = table.rect(ofRow: row)
            return table.convert(NSPoint(x: 90, y: rect.minY + rect.height * fraction), to: nil)
        }
        let start = [folder(0), folder(1), folder(2)]
        let file = folder(3).appendingPathComponent("file 0.txt").normalizedFileURL
        for row in 0...3 {
            for fraction in [0.1, 0.5, 0.9] {
                if row == 0, fraction == 0.5, let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"], let view = window.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/sidebar.png"))
                }
                store.favorites.forEach(store.removeFavorite)
                start.forEach(store.addFavorite)
                ClickTests.pump(0.2)
                drop([folder(3), file], in: window, at: point(row: row, fraction))
                print("row \(row) at \(fraction): \(names)")
                XCTAssertEqual(Set(store.favorites), Set(start + [folder(3), file]), "row \(row) at \(fraction)")
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "nothing is moved")
        for index in 0..<3 {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder(index).path), ["file 0.txt"], "nothing is copied")
        }
        XCTAssertTrue(TransferQueue.shared.activeJobs.isEmpty)
    }

    func testInsertKeepsOrderMovesExistingAndRejectsServers() {
        XCTAssertTrue(store.insertFavorites([folder(3)], at: 1))
        XCTAssertEqual(names, ["Folder 00", "Folder 03", "Folder 01", "Folder 02"])
        store.insertFavorites([folder(0)], at: 3)
        XCTAssertEqual(names, ["Folder 03", "Folder 01", "Folder 00", "Folder 02"])
        XCTAssertFalse(store.insertFavorites([URL(string: "sftp://host/x")!, root.appendingPathComponent("gone")], at: 0))
        XCTAssertEqual(store.favorites.count, 4)
    }
}
