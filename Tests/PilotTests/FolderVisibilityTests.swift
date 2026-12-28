import AppKit
import SwiftUI
import XCTest
@testable import Pilot

@MainActor
final class FolderVisibilityTests: XCTestCase {
    private var root: URL!
    private var defaultShows = false
    private let fm = FileManager.default

    override func setUp() async throws {
        defaultShows = AppSettings.shared.showHidden
        AppSettings.shared.showHidden = false
        root = try ClickTests.makeTree(folders: 2, filesInEach: 1)
        for url in [root!, folder(0), folder(1)] { try Data().write(to: url.appendingPathComponent(".secret")) }
    }

    override func tearDown() async throws {
        AppSettings.shared.showHidden = defaultShows
        try fm.removeItem(at: root)
    }

    private func folder(_ index: Int) -> URL { root.appendingPathComponent("Folder 0\(index)").normalizedFileURL }
    private func showsSecret(_ pane: PaneModel) -> Bool { pane.items.contains { $0.name == ".secret" } }

    // MARK: Hidden files

    func testEachFolderRemembersItsChoice() throws {
        let pane = PaneModel(url: folder(0))
        XCTAssertFalse(showsSecret(pane))
        pane.showsHidden = true
        XCTAssertTrue(showsSecret(pane))
        pane.navigate(to: folder(1))
        XCTAssertFalse(showsSecret(pane), "another folder is not affected")
        pane.goBack()
        XCTAssertTrue(showsSecret(pane))
        XCTAssertFalse(AppSettings.shared.showHidden)

        let renamed = root.appendingPathComponent("Renamed")
        try fm.moveItem(at: folder(0), to: renamed)
        XCTAssertTrue(showsSecret(PaneModel(url: renamed)))
    }

    func testDefaultAppliesOnlyToFoldersWithoutChoice() {
        let hiding = PaneModel(url: folder(0)), other = PaneModel(url: folder(1))
        HiddenFilesStore.set(false, for: folder(0))
        AppSettings.shared.showHidden = true
        hiding.reload(); other.reload()
        XCTAssertFalse(showsSecret(hiding))
        XCTAssertTrue(showsSecret(other))
        hiding.useDefaultShowsHidden()
        XCTAssertTrue(showsSecret(hiding))
        XCTAssertFalse(hiding.hasOwnShowsHidden)
    }

    func testMenuChangesOneColumnOnly() throws {
        let browser = BrowserModel(url: root)
        let pane = browser.activePane
        pane.viewMode = .columns
        pane.selection = [folder(0)]
        _ = ClickTests.prepareApp
        let menu = FileMenu(ids: [folder(0)], folder: root, pane: pane, tab: browser.selectedTab, browser: browser).make()
        let item = try XCTUnwrap(menu.items.first { $0.title == "Show Hidden Files Inside" })
        XCTAssertEqual(item.state, .off)
        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        XCTAssertTrue(pane.listing(of: folder(0)).contains { $0.name == ".secret" })
        XCTAssertFalse(showsSecret(pane))
        XCTAssertEqual(pane.selection, [folder(0)])
    }

    func testBothPanesFollowAndSelectionOfHiddenFilesIsDropped() {
        let browser = BrowserModel(url: root)
        browser.selectedTab.toggleDualPane()
        let left = browser.selectedTab.left, right = browser.selectedTab.right!
        left.showsHidden = true
        XCTAssertTrue(showsSecret(left) && showsSecret(right))
        right.selection = [root.appendingPathComponent(".secret").normalizedFileURL]
        left.showsHidden = false
        XCTAssertTrue(right.selection.isEmpty)
    }

    // MARK: Locations

    private func makeStore(_ name: String) throws -> (LocationStore, UserDefaults) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let disk = Location(url: URL(fileURLWithPath: "/"), kind: .disk)
        let cloud = Location(url: folder(0), kind: .cloud)
        return (LocationStore(defaults: defaults) { [disk, cloud] }, defaults)
    }

    func testLocationsAreAddedHiddenAndRemembered() throws {
        let name = "pilot-test-\(UUID().uuidString)"
        let (store, defaults) = try makeStore(name)
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(store.visible.count, 2)
        store.add(folder(1))
        store.add(folder(1))
        XCTAssertEqual(store.visible.map(\.url), [URL(fileURLWithPath: "/"), folder(0), folder(1)])

        store.remove(store.all[1])
        XCTAssertEqual(store.hidden.map(\.url), [folder(0)], "a found location can be shown again")
        let (reopened, _) = try makeStore(name)
        XCTAssertEqual(reopened.visible.map(\.url), [URL(fileURLWithPath: "/"), folder(1)])

        reopened.add(folder(0))
        XCTAssertEqual(reopened.visible.count, 3, "adding a hidden one shows it")
        XCTAssertEqual(reopened.all.count, 3)
        reopened.remove(try XCTUnwrap(reopened.all.last))
        XCTAssertEqual(reopened.all.count, 2, "an added folder is forgotten")
        XCTAssertTrue(fm.fileExists(atPath: folder(1).path))
    }

    func testLocationsCanBeReordered() throws {
        let name = "pilot-test-\(UUID().uuidString)"
        let (store, defaults) = try makeStore(name)
        defer { defaults.removePersistentDomain(forName: name) }
        let disk = URL(fileURLWithPath: "/")
        store.add(folder(1))
        store.move(from: [2], to: 0)
        XCTAssertEqual(store.all.map(\.url), [folder(1), disk, folder(0)])
        XCTAssertEqual(try makeStore(name).0.all.map(\.url), [folder(1), disk, folder(0)])

        store.setVisible(false, for: store.all[1])
        store.moveVisible(from: [1], to: 0)
        XCTAssertEqual(store.visible.map(\.url), [folder(0), folder(1)])
        XCTAssertEqual(store.all.map(\.url), [folder(0), disk, folder(1)], "the hidden one keeps its place")
    }

    func testSidebarOrderIsCompletedAndShown() throws {
        XCTAssertEqual(SidebarSection.order(from: []), SidebarSection.allCases)
        XCTAssertEqual(SidebarSection.order(from: ["locations", "gone", "locations", "servers"]), [.locations, .servers, .favorites, .recent])

        let settings = AppSettings.shared
        let order = settings.sidebarOrder
        defer { settings.sidebarOrder = order }
        settings.sidebarOrder = [.locations, .favorites, .servers, .recent]
        let browser = BrowserModel(url: root)
        let window = ClickTests.show(SidebarView(browser: browser), size: NSSize(width: 260, height: 760))
        defer { window.close() }
        let table = try XCTUnwrap(ClickTests.tables(in: window.contentView!).first)
        ClickTests.click(row: 1, x: 90, in: table)
        ClickTests.pump(0.3)
        XCTAssertEqual(browser.activePane.url, LocationStore.shared.visible.first?.url, "Locations is on top now")
        XCTAssertEqual(AppSettings().sidebarOrder.first, .locations)
    }

    /// Every label must fit: nothing may be wider than the window's content.
    func testSettingsAreWideEnough() throws {
        for tab in ["general", "sidebar"] {
            let host = tab == "general"
                ? NSHostingView(rootView: AnyView(GeneralSettings().environment(AppSettings.shared)))
                : NSHostingView(rootView: AnyView(SidebarSettings().environment(AppSettings.shared)))
            let size = host.fittingSize
            XCTAssertGreaterThanOrEqual(size.width, 460)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            window.orderFrontRegardless()
            defer { window.close() }
            ClickTests.pump(0.4)
            func controls(_ view: NSView) -> [NSView] { (view is NSButton || view is NSPopUpButton ? [view] : []) + view.subviews.flatMap(controls) }
            for control in controls(host) {
                let frame = control.convert(control.bounds, to: host)
                XCTAssert(frame.minX >= 0 && frame.maxX <= size.width, "\(tab): \(frame) exceeds \(size)")
            }
            print("\(tab): \(size)")
            if let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"] {
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    NSColor(white: 0.2, alpha: 1).setFill()
                    host.bounds.fill()
                    NSGraphicsContext.restoreGraphicsState()
                }
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/tab-\(tab).png"))
            }
        }
    }

    func testCloudTitles() {
        func title(_ name: String) -> String { Location(url: URL(fileURLWithPath: "/x/\(name)", isDirectory: true), kind: .cloud).title }
        XCTAssertEqual(title("OneDrive-Firma-Nord"), "OneDrive – Firma-Nord")
        XCTAssertEqual(title("GoogleDrive-me@example.com"), "Google Drive – me@example.com")
        XCTAssertEqual(title("Dropbox"), "Dropbox")
        XCTAssertEqual(title("com~apple~CloudDocs"), "iCloud Drive")
    }

    func testSidebarAndSettingsShowLocations() throws {
        let store = LocationStore.shared
        store.add(folder(1))
        defer { store.all.filter { $0.url == folder(1) }.forEach(store.remove) }
        let sidebar = ClickTests.show(SidebarView(browser: BrowserModel(url: root)), size: NSSize(width: 260, height: 760))
        let settings = ClickTests.show(SidebarSettings(), size: NSSize(width: 520, height: 520))
        defer { sidebar.close(); settings.close() }
        ClickTests.pump(0.3)
        guard let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"] else { return }
        for (window, name) in [(sidebar, "locations"), (settings, "settings")] {
            let view = try XCTUnwrap(window.contentView)
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
    }
}
