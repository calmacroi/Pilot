import AppKit
import SwiftUI
import XCTest
@testable import Pilot

@MainActor
final class SidebarTransparencyTests: XCTestCase {
    private let settings = AppSettings.shared
    private var original = 100

    override func setUp() async throws { original = settings.sidebarTransparency }
    override func tearDown() async throws { settings.sidebarTransparency = original }

    func testSavedValueStaysInRange() throws {
        let name = "SidebarTransparencyTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.removePersistentDomain(forName: name)
        XCTAssertEqual(AppSettings(defaults: defaults).sidebarTransparency, 100)
        for (saved, expected) in [(0, 0), (35, 35), (100, 100), (-5, 0), (400, 100)] {
            defaults.set(saved, forKey: "sidebarTransparency")
            XCTAssertEqual(AppSettings(defaults: defaults).sidebarTransparency, expected)
        }
    }

    /// Whatever lies behind the sidebar, here red, shows through as much as chosen.
    func testBackgroundShowsThrough() throws {
        let view = SidebarView(browser: BrowserModel()).environment(settings).background(Color(red: 1, green: 0, blue: 0))
        let window = ClickTests.show(view, size: NSSize(width: 220, height: 700))
        defer { window.close() }
        for (percent, range) in [(0, -0.05...0.05), (50, 0.35...0.6), (100, 0.8...1.0)] {
            settings.sidebarTransparency = percent
            // Beside the Drop Stack and beside the list; neither has text there.
            for color in try colors(of: try XCTUnwrap(window.contentView), name: "transparency-\(percent)", at: [NSPoint(x: 3, y: 660), NSPoint(x: 3, y: 300)]) {
                XCTAssertTrue(range.contains(color.redComponent - color.greenComponent), "\(percent) %: \(color)")
            }
        }
    }

    /// The window's sidebar column gets the background over its whole size, including under the toolbar.
    func testBackgroundFillsSidebarOfWindow() throws {
        let window = ClickTests.show(BrowserWindow().environment(settings))
        defer { window.close() }
        settings.sidebarTransparency = 0
        ClickTests.pump(0.4)
        let tables = ClickTests.tables(in: try XCTUnwrap(window.contentView))
        var column: NSView? = try XCTUnwrap(tables.first { !($0 is FileTableView) })
        // Images of the whole window leave out the glass the sidebar sits in, so look at its content.
        while let view = column, !String(describing: type(of: view)).hasPrefix("NSHostingView") { column = view.superview }
        let sidebar = try XCTUnwrap(column)
        XCTAssertLessThan(sidebar.bounds.width, 320)
        let points = [2, sidebar.bounds.height / 2, sidebar.bounds.height - 40].map { NSPoint(x: 4, y: $0) }
        var expected: NSColor?
        window.effectiveAppearance.performAsCurrentDrawingAppearance { expected = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) }
        for color in try colors(of: sidebar, name: "window-sidebar-0", at: points) {
            XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.01)
            XCTAssertEqual(color.brightnessComponent, try XCTUnwrap(expected).brightnessComponent, accuracy: 0.06)
        }
        settings.sidebarTransparency = 100
        for color in try colors(of: sidebar, name: "window-sidebar-100", at: points) {
            XCTAssertEqual(color.alphaComponent, 0, accuracy: 0.05)
        }
    }

    /// Colors shown at points measured from the top left.
    private func colors(of content: NSView, name: String, at points: [NSPoint]) throws -> [NSColor] {
        ClickTests.pump(0.4)
        let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        let scale = CGFloat(rep.pixelsHigh) / content.bounds.height
        return try points.map { try XCTUnwrap(rep.colorAt(x: Int($0.x * scale), y: Int($0.y * scale))?.usingColorSpace(.sRGB)) }
    }

    func testSettingsPage() throws {
        settings.sidebarTransparency = 40
        let host = NSHostingView(rootView: SidebarSettings().environment(settings).background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        ClickTests.pump(0.3)
        XCTAssertLessThan(host.fittingSize.height, 700, "must fit on a small screen")
        guard let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"] else { return }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/settings-sidebar.png"))
    }
}
