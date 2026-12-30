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
        for label in FileLabel.standard {
            try FileLabelStore.set(label, on: folder(0))
            XCTAssertEqual(FileItem(url: folder(0))?.label, label)
            XCTAssertEqual(try system(folder(0)).number, label.number)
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

    func testCustomColorRoundTripsAndFinderGetsTheClosest() throws {
        for (hex, closest) in [("#1F8A70", FileLabel.green), ("#FF5733", .red), ("#8B4513", .orange), ("#000000", .gray), ("#FFFFFF", .gray), ("#00AEEF", .blue), ("#FF00AA", .purple)] {
            let label = try XCTUnwrap(FileLabel(hex: hex))
            XCTAssertEqual(FileLabel(color: label.color), label)
            try setTags(["Kunde"], on: folder(0))
            try FileLabelStore.set(.red, on: folder(0))
            try FileLabelStore.set(label, on: folder(0))
            XCTAssertEqual(FileItem(url: folder(0))?.label, label)
            XCTAssertEqual(try system(folder(0)).tags, ["Kunde", hex])
            XCTAssertEqual(try system(folder(0)).number, closest.number, hex)
            try FileLabelStore.set(nil, on: folder(0))
            XCTAssertEqual(try system(folder(0)).tags, ["Kunde"])
        }
        for text in ["", "red", "#12345", "#1234567", "#GG0000"] { XCTAssertNil(FileLabel(hex: text), text) }
    }

    func testPickedColorIsAppliedAndJoinsTheColors() throws {
        _ = ClickTests.prepareApp
        let settings = AppSettings.shared, before = settings.customLabels
        settings.customLabels = []
        defer { settings.customLabels = before; NSColorPanel.shared.orderOut(nil) }
        let browser = BrowserModel(url: root), pane = browser.activePane
        let urls = [folder(3), folder(4)]
        func colorMenu() throws -> NSMenu {
            let menu = FileMenu(ids: Set(urls), folder: root, pane: pane, tab: browser.selectedTab, browser: browser).make()
            return try XCTUnwrap(menu.items.first { $0.title == "Color" }?.submenu)
        }
        func choose(_ hex: String) throws {
            let item = try XCTUnwrap(colorMenu().items.first { $0.title == "Other Color…" })
            NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
            XCTAssertTrue(NSColorPanel.shared.isVisible)
            NSColorPanel.shared.color = NSColor(srgbRed: 0.9, green: 0.1, blue: 0.9, alpha: 1)
            NSColorPanel.shared.color = try XCTUnwrap(FileLabel(hex: hex)).color
            let button = try XCTUnwrap(NSColorPanel.shared.accessoryView?.subviews.first as? NSButton)
            button.performClick(nil)
            XCTAssertFalse(NSColorPanel.shared.isVisible)
        }
        let teal = try XCTUnwrap(FileLabel(hex: "#1F8A70")), brown = try XCTUnwrap(FileLabel(hex: "#8B4513"))
        try choose("#1F8A70")
        XCTAssertEqual(urls.map { FileLabelStore.label(of: $0) }, [teal, teal])
        XCTAssertEqual(settings.customLabels, [teal], "colors tried on the way are not added")
        try choose("#1F8A70")
        XCTAssertEqual(urls.map { FileLabelStore.label(of: $0) }, [teal, teal], "choosing it again keeps it")
        try choose("#8B4513")
        XCTAssertEqual(settings.customLabels, [teal, brown])
        XCTAssertEqual(AppSettings().customLabels, [teal, brown], "saved")
        XCTAssertEqual(try colorMenu().items.map(\.title),
                       ["None"] + FileLabel.standard.map(\.title) + ["", "#1F8A70", "#8B4513", "", "Other Color…"])
        settings.customLabels = []
        XCTAssertTrue(try colorMenu().items.contains { $0.title == "#8B4513" && $0.state == .on }, "files keep a removed color")
    }

    func testCustomColorsAreShown() throws {
        let settings = AppSettings.shared
        let (before, style, mode) = (settings.customLabels, settings.labelStyle, settings.defaultViewMode)
        defer { settings.customLabels = before; settings.labelStyle = style; settings.defaultViewMode = mode }
        let labels = ["#1F8A70", "#8B4513", "#00AEEF", "#FF00AA", "#1B2A49", "#F5D9B0", "#000000", "#FFFFFF"].compactMap(FileLabel.init(hex:))
        settings.customLabels = labels
        settings.labelStyle = .row
        for (index, label) in labels.enumerated() { try FileLabelStore.set(label, on: folder(index)) }
        let browser = BrowserModel(url: root)
        browser.activePane.viewMode = .list
        browser.activePane.selection = [folder(1)]
        let content = HStack(spacing: 0) {
            TabContentView(tab: browser.selectedTab, browser: browser)
            InspectorView(browser: browser).frame(width: 270)
        }
        let window = ClickTests.show(content.environment(settings), size: NSSize(width: 900, height: 520))
        defer { window.close() }
        let table = try XCTUnwrap(ClickTests.tables(in: window.contentView!).first)
        XCTAssertEqual((0..<9).map { (table.rowView(atRow: $0, makeIfNecessary: true) as? LabelRowView)?.label }, labels + [nil])
        XCTAssertEqual(browser.activePane.selection, [folder(1)])
        snapshot(window, "custom-colors")
        let general = ClickTests.show(GeneralSettings().environment(settings), size: NSSize(width: 560, height: 420))
        defer { general.close() }
        snapshot(general, "custom-settings")
    }

    /// Rows, names, folder icons and the sidebar all show the chosen value itself, not a mix with the background.
    func testChosenColorIsShownExactly() throws {
        let settings = AppSettings.shared, store = SidebarStore.shared
        let (style, tints, mode, favorites) = (settings.labelStyle, settings.tintsFolderIcons, settings.defaultViewMode, store.favorites)
        favorites.forEach(store.removeFavorite)
        defer {
            store.favorites.forEach(store.removeFavorite)
            favorites.forEach(store.addFavorite)
            settings.labelStyle = style; settings.tintsFolderIcons = tints; settings.defaultViewMode = mode
        }
        settings.labelStyle = .row
        settings.tintsFolderIcons = true
        let labels = ["#FF9433", "#1F8A70", "#1B2A49", "#F5D9B0", "#FFFFFF"].compactMap(FileLabel.init(hex:))
        for (index, label) in labels.enumerated() {
            try FileLabelStore.set(label, on: folder(index))
            store.addFavorite(folder(index))
        }

        /// sRGB values at a point from the top left; `NSBitmapImageRep.colorAt` mixes up color spaces.
        func pixel(_ size: NSSize, x: Int, y: Int, _ draw: () -> Void) throws -> [Int] {
            let (width, height) = (Int(size.width), Int(size.height))
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            draw()
            NSGraphicsContext.restoreGraphicsState()
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self) + (y * width + x) * 4
            return (0..<3).map { Int(bytes[$0]) }
        }
        func check(_ shown: [Int], _ label: FileLabel, _ place: String, line: UInt = #line) throws {
            let value = try XCTUnwrap(Int(try XCTUnwrap(label.hex).dropFirst(), radix: 16))
            for (a, b) in zip(shown, [value >> 16 & 255, value >> 8 & 255, value & 255]) {
                XCTAssertEqual(a, b, accuracy: 2, "\(place) \(label.title): \(shown)", line: line)
            }
        }

        for (index, label) in labels.enumerated() {
            let icon = IconCache.icon(for: try XCTUnwrap(FileItem(url: folder(index))))
            for side in [16, 32, 256] {
                let rect = NSRect(x: 0, y: 0, width: side, height: side)
                for y in [0.5, 0.6, 0.7] {
                    try check(try pixel(rect.size, x: side / 2, y: Int(Double(side) * y)) { icon.draw(in: rect) }, label, "icon \(side) at \(y)")
                }
            }
            let row = LabelRowView(frame: NSRect(x: 0, y: 0, width: 60, height: 22))
            row.label = label
            try check(try pixel(row.bounds.size, x: 30, y: 11) { row.drawBackground(in: row.bounds) }, label, "row")
        }

        let browser = BrowserModel(url: root)
        browser.activePane.viewMode = .list
        browser.activePane.selection = [folder(0)]
        let content = HStack(spacing: 0) {
            SidebarView(browser: browser).frame(width: 220)
            TabContentView(tab: browser.selectedTab, browser: browser)
            InspectorView(browser: browser).frame(width: 270)
        }
        let window = ClickTests.show(content, size: NSSize(width: 1100, height: 520))
        defer { window.close() }
        let view = try XCTUnwrap(window.contentView)
        let sidebar = try XCTUnwrap(ClickTests.tables(in: view).first { !($0 is FileTableView) })
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        for (index, label) in labels.enumerated() {
            let point = sidebar.convert(NSPoint(x: 180, y: sidebar.rect(ofRow: index + 1).midY), to: view)
            let y = view.isFlipped ? point.y : view.bounds.height - point.y
            try check(try pixel(view.bounds.size, x: Int(point.x), y: Int(y)) { _ = rep.draw(in: view.bounds) }, label, "sidebar")
        }
        snapshot(window, "exact-row")
        settings.labelStyle = .name
        ClickTests.pump(0.3)
        snapshot(window, "exact-name")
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
        for (index, label) in FileLabel.standard.enumerated() { try FileLabelStore.set(label, on: folder(index)) }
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
            XCTAssertEqual(shown(), FileLabel.standard + [nil, nil])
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
        for (index, label) in FileLabel.standard.enumerated() {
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
