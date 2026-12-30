import AppKit
import SwiftUI
import XCTest
@testable import Pilot

@MainActor
final class HelpTests: XCTestCase {
    func testTopicsAreCompleteAndLinked() throws {
        let ids = HelpContent.topics.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "ids must be unique")
        for topic in HelpContent.topics {
            XCTAssertFalse(topic.blocks.isEmpty, topic.id)
            XCTAssertNotNil(NSImage(systemSymbolName: topic.symbol, accessibilityDescription: nil), "\(topic.id): \(topic.symbol)")
            for id in topic.related { XCTAssertNotNil(HelpContent.topic(id), "\(topic.id) links to \(id)") }
            XCTAssertFalse(topic.related.contains(topic.id))
            for text in topic.blocks.flatMap(\.texts) {
                let shown = String(try AttributedString(markdown: text).characters)
                XCTAssertFalse(shown.contains("**") || shown.contains("`"), "unfinished Markdown in \(topic.id): \(text)")
            }
        }
    }

    func testSearch() {
        func ids(_ text: String) -> [String] { HelpContent.search(text).flatMap(\.topics).map(\.id) }
        XCTAssertEqual(ids(""), HelpContent.topics.map(\.id))
        XCTAssertEqual(ids("renaming").first, "rename")
        XCTAssertEqual(ids("Sorting").first, "sorting", "titles come first")
        XCTAssertTrue(ids("password keychain").contains("sftp"))
        XCTAssertTrue(ids("onedrive").contains("sidebar"))
        XCTAssertTrue(ids("⌘K").contains("shortcuts"))
        XCTAssertEqual(ids("xyzzy"), [])
    }

    func testEveryTopicIsShown() throws {
        let navigator = HelpNavigator.shared
        defer { navigator.topicID = "welcome" }
        let window = ClickTests.show(HelpView().background(Color(nsColor: .windowBackgroundColor)), size: NSSize(width: 860, height: 620))
        defer { window.close() }
        ClickTests.pump(0.3)
        let contents = try XCTUnwrap(ClickTests.tables(in: try XCTUnwrap(window.contentView)).first)
        XCTAssertEqual(contents.numberOfRows, HelpContent.topics.count + HelpContent.chapters.count)
        XCTAssertGreaterThanOrEqual(contents.visibleRect.width, 190, "titles need room")
        for topic in HelpContent.topics {
            let host = NSHostingView(rootView: HelpTopicView(topic: topic) { _ in }.frame(width: 600, height: 1400).background(Color(nsColor: .windowBackgroundColor)))
            host.frame = NSRect(x: 0, y: 0, width: 600, height: 1400)
            navigator.topicID = topic.id
            ClickTests.pump(0.03)
            guard let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"] else { continue }
            host.appearance = NSAppearance(named: .aqua)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/help-\(topic.id).png"))
        }
        guard let folder = ProcessInfo.processInfo.environment["PILOT_SNAPSHOTS"] else { return }
        navigator.topicID = "sftp"
        ClickTests.pump(0.4)
        let view = try XCTUnwrap(window.contentView)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        // The sidebar is translucent, so its text needs something behind it to be readable.
        let image = NSImage(size: view.bounds.size, flipped: false) { rect in
            NSColor.darkGray.setFill()
            rect.fill()
            return rep.draw(in: rect)
        }
        let png = NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:])
        try png?.write(to: URL(fileURLWithPath: "\(folder)/help-window.png"))
    }
}
