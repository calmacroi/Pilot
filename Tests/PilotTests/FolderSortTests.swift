import AppKit
import SwiftUI
import XCTest
@testable import Pilot

@MainActor
final class FolderSortTests: XCTestCase {
    private var root: URL!
    private var defaultOrder: [SortCriterion] = []
    private let fm = FileManager.default

    override func setUp() async throws {
        defaultOrder = AppSettings.shared.defaultSortCriteria
        AppSettings.shared.defaultSortCriteria = SortCriterion.defaultOrder
        root = try ClickTests.makeTree(folders: 2, filesInEach: 0)
        for index in 0..<2 {
            for (name, size) in [("a", 1), ("b", 3), ("c", 2)] {
                try Data(count: size).write(to: folder(index).appendingPathComponent(name))
            }
        }
    }

    override func tearDown() async throws {
        AppSettings.shared.defaultSortCriteria = defaultOrder
        for url in [root!, folder(0), folder(1)] where FolderSortStore.order(for: url) != nil { FolderSortStore.set(nil, for: url) }
        try fm.removeItem(at: root)
    }

    private func folder(_ index: Int) -> URL { root.appendingPathComponent("Folder 0\(index)").normalizedFileURL }
    private func names(_ pane: PaneModel) -> String { pane.items.map(\.name).joined() }

    func testEachFolderKeepsItsOwnOrder() {
        let pane = PaneModel(url: folder(0))
        pane.sortCriteria = [SortCriterion(.size)]
        XCTAssertEqual(names(pane), "bca")
        XCTAssertTrue(pane.hasOwnSort)
        pane.navigate(to: folder(1))
        XCTAssertEqual(names(pane), "abc", "another folder is not affected")
        XCTAssertFalse(pane.hasOwnSort)
        pane.sortCriteria = [SortCriterion(.name, ascending: false)]
        XCTAssertEqual(names(pane), "cba")
        pane.goBack()
        XCTAssertEqual(names(pane), "bca")
        XCTAssertEqual(names(PaneModel(url: folder(1))), "cba", "a new pane reads it from the folder")
        XCTAssertEqual(AppSettings.shared.defaultSortCriteria, SortCriterion.defaultOrder)
    }

    func testOrderSurvivesRenamingTheFolder() throws {
        PaneModel(url: folder(0)).sortCriteria = [SortCriterion(.size)]
        let renamed = root.appendingPathComponent("Renamed")
        try fm.moveItem(at: folder(0), to: renamed)
        XCTAssertEqual(names(PaneModel(url: renamed)), "bca")
    }

    func testDefaultAppliesOnlyToFoldersWithoutOwnOrder() {
        let browser = BrowserModel(url: folder(0))
        let pane = browser.activePane
        pane.sortCriteria = [SortCriterion(.size)]
        browser.newTab(at: folder(1))
        let other = browser.activePane
        other.sortCriteria = [SortCriterion(.name, ascending: false)]
        other.makeSortDefault()
        XCTAssertFalse(other.hasOwnSort)
        XCTAssertEqual(names(other), "cba")
        XCTAssertEqual(names(pane), "bca")
        pane.useDefaultSort()
        XCTAssertEqual(names(pane), "cba")
    }

    func testPanesShowingTheSameFolderStayInStep() {
        let browser = BrowserModel(url: folder(0))
        browser.selectedTab.toggleDualPane()
        browser.selectedTab.left.sortCriteria = [SortCriterion(.size)]
        XCTAssertEqual(browser.selectedTab.right.map(names), "bca")
    }

    func testReadOnlyFoldersAreRememberedToo() {
        chmod(folder(0).path, 0o500)
        defer { chmod(folder(0).path, 0o700) }
        PaneModel(url: folder(0)).sortCriteria = [SortCriterion(.size)]
        XCTAssertEqual(names(PaneModel(url: folder(0))), "bca")
        FolderSortStore.set(nil, for: folder(0))
        XCTAssertNil(FolderSortStore.order(for: folder(0)))
    }

    func testServerFoldersAreRememberedByAddress() {
        let url = URL(string: "sftp://sort-test.invalid/data")!
        FolderSortStore.set([SortCriterion(.size)], for: url)
        XCTAssertEqual(FolderSortStore.order(for: url), [SortCriterion(.size)])
        FolderSortStore.set(nil, for: url)
        XCTAssertNil(FolderSortStore.order(for: url))
    }

    func testColumnsFollowTheirOwnFolders() {
        PaneModel(url: folder(0)).sortCriteria = [SortCriterion(.size)]
        PaneModel(url: root).sortCriteria = [SortCriterion(.name, ascending: false)]
        let pane = PaneModel(url: root)
        XCTAssertEqual(pane.items.map(\.name), ["Folder 01", "Folder 00"])
        XCTAssertEqual(pane.listing(of: folder(0)).map(\.name), ["b", "c", "a"])
        XCTAssertEqual(pane.listing(of: folder(1)).map(\.name), ["a", "b", "c"])
    }

    func testHeaderClickAndNavigationInAWindow() throws {
        let browser = BrowserModel(url: folder(0))
        let pane = browser.activePane
        pane.viewMode = .list
        let window = ClickTests.show(TabContentView(tab: browser.selectedTab, browser: browser), size: NSSize(width: 900, height: 300))
        defer { window.close() }
        let table = try XCTUnwrap(ClickTests.tables(in: window.contentView!).first)
        XCTAssertFalse(pane.hasOwnSort, "just showing a folder must not give it an order")
        table.sortDescriptors = [NSSortDescriptor(key: "size", ascending: false)]
        ClickTests.pump(0.2)
        XCTAssertEqual(names(pane), "bca")
        if let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"], let view = window.contentView {
            window.appearance = NSAppearance(named: .darkAqua)
            ClickTests.pump(0.2)
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/sort.png"))
        }
        pane.navigate(to: folder(1))
        ClickTests.pump(0.2)
        XCTAssertEqual(table.sortDescriptors.first?.key, "name")
        XCTAssertFalse(pane.hasOwnSort, "opening the next folder must not copy the order")
        XCTAssertEqual(FolderSortStore.order(for: folder(0)), [SortCriterion(.size)])
    }
}
