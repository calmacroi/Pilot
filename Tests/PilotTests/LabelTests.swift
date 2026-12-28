import AppKit
import SwiftUI
import XCTest
@testable import Pilot

@MainActor
final class LabelTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws { root = try ClickTests.makeTree(folders: 9, filesInEach: 2) }
    override func tearDown() async throws { try FileManager.default.removeItem(at: root) }

    private func folder(_ index: Int) -> URL { root.appendingPathComponent(String(format: "Folder %02d", index)).normalizedFileURL }

    private func setTags(_ tags: [String], on url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: tags, format: .binary, options: 0)
        XCTAssertEqual(data.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:_kMDItemUserTags", $0.baseAddress, data.count, 0, 0) }, 0)
    }

    /// What the system reports, read through a new URL because values are cached per URL.
    private func system(_ url: URL) throws -> (number: Int?, tags: [String]) {
        let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.labelNumberKey, .tagNamesKey])
        return (values.labelNumber, values.tagNames ?? [])
    }

    func testEveryColorRoundTrips() throws {
        for label in FileLabel.allCases {
            try FileLabelStore.set(label, on: folder(0))
            XCTAssertEqual(FileItem(url: folder(0))?.label, label)
            XCTAssertEqual(try system(folder(0)).number, label.rawValue)
            XCTAssertEqual(try system(folder(0)).tags.count, 1, "a new color replaces the old one")
        }
        try FileLabelStore.set(nil, on: folder(0))
        XCTAssertNil(FileItem(url: folder(0))?.label)
        XCTAssertEqual(try system(folder(0)).tags, [])
    }

    func testReadsColorsSetElsewhereAndKeepsOwnTags() throws {
        try setTags(["Kunde", "Rot\n6"], on: folder(1))
        XCTAssertEqual(FileItem(url: folder(1))?.label, .red)
        try FileLabelStore.set(.blue, on: folder(1))
        XCTAssertEqual(FileItem(url: folder(1))?.label, .blue)
        XCTAssertEqual(try system(folder(1)).tags.first, "Kunde")
        XCTAssertEqual(try system(folder(1)).tags.count, 2, "the German red is recognized and replaced")
        try FileLabelStore.set(nil, on: folder(1))
        XCTAssertEqual(try system(folder(1)).tags, ["Kunde"])
        XCTAssertNil(FileItem(url: folder(1))?.label)

        var url = folder(2), values = URLResourceValues()
        values.labelNumber = 3
        try url.setResourceValues(values)
        XCTAssertEqual(FileItem(url: folder(2))?.label, .purple)
    }

    func testMenuColorsSelectionAndListingFollows() throws {
        let browser = BrowserModel(url: root)
        let pane = browser.activePane
        let urls = [folder(3), folder(4)]
        func pick(_ title: String) throws {
            let menu = FileMenu(ids: Set(urls), folder: root, pane: pane, tab: browser.selectedTab, browser: browser).make()
            let colors = try XCTUnwrap(menu.items.first { $0.title == "Color" }?.submenu)
            let item = try XCTUnwrap(colors.items.first { $0.title == title })
            NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        }
        _ = ClickTests.prepareApp
        func labels() -> [FileLabel?] { urls.map { url in pane.items.first { $0.url == url }?.label } }
        try pick("Green")
        XCTAssertEqual(labels(), [.green, .green])
        try pick("Orange")
        XCTAssertEqual(labels(), [.orange, .orange])
        try pick("Orange")
        XCTAssertEqual(labels(), [nil, nil], "picking the same color again removes it")
        XCTAssertNil(browser.errorMessage)
    }

    func testColorsSetInFinderAppearWhenPilotBecomesActive() throws {
        let browser = BrowserModel(url: root)
        try setTags(["Red\n6"], on: folder(5))
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertEqual(browser.activePane.items.first { $0.url == folder(5) }?.label, .red)
    }

    func testReadOnlyItemReportsWhy() throws {
        chmod(folder(6).path, 0o500)
        defer { chmod(folder(6).path, 0o700) }
        let browser = BrowserModel(url: root)
        browser.setLabel(.red, on: [folder(6)])
        XCTAssertTrue(browser.errorMessage?.contains("Folder 06") == true)
    }

    func testRowsShowColorInBothViews() throws {
        for (index, label) in FileLabel.allCases.enumerated() { try FileLabelStore.set(label, on: folder(index)) }
        let settings = AppSettings.shared
        let (style, mode) = (settings.labelStyle, settings.defaultViewMode)
        defer { settings.labelStyle = style; settings.defaultViewMode = mode }
        for mode in ViewMode.allCases {
            let browser = BrowserModel(url: root)
            browser.activePane.viewMode = mode
            settings.labelStyle = .row
            let window = ClickTests.show(TabContentView(tab: browser.selectedTab, browser: browser), size: NSSize(width: 800, height: 300))
            defer { window.close() }
            let table = try XCTUnwrap(ClickTests.tables(in: window.contentView!).first)
            func shown() -> [FileLabel?] { (0..<9).map { (table.rowView(atRow: $0, makeIfNecessary: true) as? LabelRowView)?.label } }
            XCTAssertEqual(shown(), FileLabel.allCases + [nil, nil])
            ClickTests.click(row: 1, x: 60, in: table)
            ClickTests.pump(0.3)
            XCTAssertEqual(browser.activePane.selection, [folder(1)], "colored rows still take clicks")
            snapshot(window, "\(mode.rawValue)-row")
            settings.labelStyle = .name
            ClickTests.pump(0.3)
            XCTAssertEqual(shown(), Array(repeating: nil, count: 9))
            snapshot(window, "\(mode.rawValue)-name")
        }
    }

    func testSidebarShowsAndFollowsColors() throws {
        let store = SidebarStore.shared, settings = AppSettings.shared
        let favorites = store.favorites, style = settings.labelStyle
        favorites.forEach(store.removeFavorite)
        defer {
            store.favorites.forEach(store.removeFavorite)
            favorites.forEach(store.addFavorite)
            settings.labelStyle = style
        }
        for (index, label) in FileLabel.allCases.enumerated() {
            try FileLabelStore.set(label, on: folder(index))
            store.addFavorite(folder(index))
        }
        store.addFavorite(folder(7))
        settings.labelStyle = .row
        let browser = BrowserModel(url: folder(2))
        let window = ClickTests.show(SidebarView(browser: browser), size: NSSize(width: 260, height: 620))
        defer { window.close() }
        let view = try XCTUnwrap(window.contentView)
        let table = try XCTUnwrap(ClickTests.tables(in: view).first)

        /// How colorful a row is right of its name.
        func saturation(row: Int) throws -> CGFloat {
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let point = table.convert(NSPoint(x: 200, y: table.rect(ofRow: row).midY), to: view)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            let y = view.isFlipped ? point.y : view.bounds.height - point.y
            return try XCTUnwrap(rep.colorAt(x: Int(point.x * scale), y: Int(y * scale))?.usingColorSpace(.deviceRGB)).saturationComponent
        }
        XCTAssertGreaterThan(try saturation(row: 1), 0.2, "red")
        XCTAssertLessThan(try saturation(row: 8), 0.1, "no color")
        snapshot(window, "sidebar-row")

        browser.setLabel(.green, on: [folder(7)])
        browser.setLabel(nil, on: [folder(0)])
        ClickTests.pump(0.4)
        XCTAssertGreaterThan(try saturation(row: 8), 0.2, "follows a new color")
        XCTAssertLessThan(try saturation(row: 1), 0.1, "follows a removed color")

        settings.labelStyle = .name
        ClickTests.pump(0.3)
        XCTAssertLessThan(try saturation(row: 8), 0.1)
        snapshot(window, "sidebar-name")
    }

    /// Saves what the window shows if `PILOT_SNAPSHOTS` names a folder.
    private func snapshot(_ window: NSWindow, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"], let view = window.contentView else { return }
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            ClickTests.pump(0.3)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(suffix).png"))
        }
        window.appearance = nil
    }
}
