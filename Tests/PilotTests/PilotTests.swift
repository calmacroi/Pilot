import Foundation
import Testing
@testable import Pilot

@Suite struct BatchRenamerTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func makeFiles(_ names: [String]) throws -> [URL] {
        try names.map { name in
            let url = folder.appendingPathComponent(name)
            try Data().write(to: url)
            return url
        }
    }

    @Test func replaceKeepsExtensionByDefault() throws {
        let urls = try makeFiles(["IMG_001.jpg", "IMG_002.jpg"])
        var options = BatchRenameOptions()
        options.find = "img_"
        options.replacement = "Holiday "
        #expect(BatchRenamer.newNames(for: urls, options: options) == ["Holiday 001.jpg", "Holiday 002.jpg"])
    }

    @Test func regexReplaceUsesCaptureGroups() throws {
        let urls = try makeFiles(["2024-05-report.txt"])
        var options = BatchRenameOptions()
        options.useRegex = true
        options.find = #"(\d{4})-(\d{2})-(.*)"#
        options.replacement = "$3 $2.$1"
        #expect(BatchRenamer.newNames(for: urls, options: options) == ["report 05.2024.txt"])
    }

    @Test func numberSequencePadsDigits() throws {
        let urls = try makeFiles(["a.png", "b.png", "c.png"])
        var options = BatchRenameOptions()
        options.mode = .number
        options.baseName = "Shot "
        options.startNumber = 9
        options.digits = 3
        #expect(BatchRenamer.newNames(for: urls, options: options) == ["Shot 009.png", "Shot 010.png", "Shot 011.png"])
    }

    @Test func detectsDuplicatesAndExistingFiles() throws {
        let urls = try makeFiles(["a.txt", "b.txt"])
        _ = try makeFiles(["taken.txt"])
        #expect(BatchRenamer.problems(for: urls, newNames: ["same.txt", "same.txt"]) == ["Duplicate name", "Duplicate name"])
        #expect(BatchRenamer.problems(for: urls, newNames: ["taken.txt", "ok.txt"]) == ["Already exists", nil])
    }

    @Test func applyCanSwapNames() throws {
        let urls = try makeFiles(["one.txt", "two.txt"])
        try "1".write(to: urls[0], atomically: true, encoding: .utf8)
        #expect(BatchRenamer.problems(for: urls, newNames: ["two.txt", "one.txt"]) == [nil, nil])
        try BatchRenamer.apply(urls, newNames: ["two.txt", "one.txt"])
        #expect(try String(contentsOf: folder.appendingPathComponent("two.txt"), encoding: .utf8) == "1")
    }
}

@Suite struct FolderComparerTests {
    @Test func classifiesItems() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-cmp-\(UUID().uuidString)")
        let left = base.appendingPathComponent("L"), right = base.appendingPathComponent("R")
        for dir in [left, right] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

        func write(_ dir: URL, _ name: String, _ text: String, age: TimeInterval) throws {
            let url = dir.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        try write(left, "only-left.txt", "x", age: 0)
        try write(right, "only-right.txt", "x", age: 0)
        try write(left, "same.txt", "same", age: 100)
        try write(right, "same.txt", "same", age: 100)
        try write(left, "changed.txt", "new content", age: 0)
        try write(right, "changed.txt", "old", age: 1000)

        func items(_ dir: URL) throws -> [FileItem] {
            try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).compactMap(FileItem.init(url:))
        }
        let result = FolderComparer.compare(left: try items(left), right: try items(right))
        #expect(result.onlyLeft.map(\.lastPathComponent) == ["only-left.txt"])
        #expect(result.onlyRight.map(\.lastPathComponent) == ["only-right.txt"])
        #expect(result.newerLeft.map(\.lastPathComponent) == ["changed.txt"])
        #expect(result.newerRight.isEmpty)
        #expect(result.identicalCount == 1)
    }
}

@Suite struct PathCompleterTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-complete-\(UUID().uuidString)")
        let fm = FileManager.default
        for dir in ["Projects", "Pictures", "photos-old", ".secret"] {
            try fm.createDirectory(at: folder.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try Data().write(to: folder.appendingPathComponent("plan.txt"))
    }

    @Test func listsFolderContentsFoldersFirst() {
        let names = PathCompleter.suggestions(for: folder.path + "/", showHidden: false).map(\.name)
        #expect(names == ["photos-old", "Pictures", "Projects", "plan.txt"])
    }

    @Test func filtersByPrefixIgnoringCase() {
        let names = PathCompleter.suggestions(for: folder.path + "/p", showHidden: false).map(\.name)
        #expect(names == ["photos-old", "Pictures", "Projects", "plan.txt"])
        let pi = PathCompleter.suggestions(for: folder.path + "/PI", showHidden: false)
        #expect(pi.map(\.name) == ["Pictures"])
        #expect(pi.first?.isDirectory == true)
        #expect(pi.first?.path == folder.path + "/Pictures")
    }

    @Test func dotfilesOnlyWhenTypedOrShown() {
        #expect(!PathCompleter.suggestions(for: folder.path + "/", showHidden: false).map(\.name).contains(".secret"))
        #expect(PathCompleter.suggestions(for: folder.path + "/.", showHidden: false).map(\.name) == [".secret"])
        #expect(PathCompleter.suggestions(for: folder.path + "/", showHidden: true).map(\.name).contains(".secret"))
    }

    @Test func keepsTildeAsTyped() {
        let suggestions = PathCompleter.suggestions(for: "~/", showHidden: false)
        #expect(!suggestions.isEmpty)
        #expect(suggestions.allSatisfy { $0.path.hasPrefix("~/") })
    }

    @Test func noSuggestionsForMissingFolderOrNoSlash() {
        #expect(PathCompleter.suggestions(for: folder.path + "/nope/", showHidden: false).isEmpty)
        #expect(PathCompleter.suggestions(for: "Users", showHidden: false).isEmpty)
    }

    @Test func commonPrefixIsCaseInsensitive() {
        #expect(PathCompleter.commonPrefix(of: ["/a/Projects", "/a/projections"]) == "/a/Project")
        #expect(PathCompleter.commonPrefix(of: ["/a/x", "/a/y"]) == "/a/")
    }
}

@Suite struct SuggestionPlacementTests {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func belowWhenItFits() {
        let field = CGRect(x: 100, y: 500, width: 400, height: 18)
        let frame = SuggestionPanel.frame(for: field, within: screen, desiredHeight: 280, minWidth: 320)
        #expect(frame.maxY == field.minY - 3)
        #expect(frame.height == 280)
    }

    @Test func aboveWhenFieldIsAtScreenBottom() {
        let field = CGRect(x: 100, y: 4, width: 400, height: 18)
        let frame = SuggestionPanel.frame(for: field, within: screen, desiredHeight: 280, minWidth: 320)
        #expect(frame.minY == field.maxY + 3)
        #expect(frame.height == 280)
    }

    @Test func aboveWhenBelowIsTooTightAndShrinksToFit() {
        let field = CGRect(x: 100, y: 120, width: 400, height: 18)
        let tall = SuggestionPanel.frame(for: field, within: CGRect(x: 0, y: 0, width: 1440, height: 300), desiredHeight: 280, minWidth: 320)
        #expect(tall.minY == field.maxY + 3)
        #expect(tall.maxY <= 300)
    }

    @Test func staysBelowWhenBelowHasMoreRoom() {
        let field = CGRect(x: 100, y: 200, width: 400, height: 18)
        let frame = SuggestionPanel.frame(for: field, within: CGRect(x: 0, y: 0, width: 1440, height: 300), desiredHeight: 280, minWidth: 320)
        #expect(frame.maxY == field.minY - 3)
        #expect(frame.minY >= 0)
    }
}

@Suite struct DropStackTests {
    @Test func resolvesFileReferenceURLsAndDeduplicates() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-stack-\(UUID().uuidString).txt")
        try Data().write(to: file)
        let reference = try #require((file as NSURL).fileReferenceURL())
        let stack = DropStack(defaults: UserDefaults(suiteName: "pilot-tests-\(UUID().uuidString)")!)
        stack.clear()
        stack.add([reference, file])
        #expect(stack.items.count == 1)
        #expect(stack.items[0].lastPathComponent == file.lastPathComponent)
        #expect(!stack.items[0].path.contains(".file/id="))
    }
}

@Suite struct SortingTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-sort-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ name: String, bytes: Int, modifiedDaysAgo: Double) throws -> FileItem {
        let url = folder.appendingPathComponent(name)
        try Data(count: bytes).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-modifiedDaysAgo * 86_400)], ofItemAtPath: url.path
        )
        return try #require(FileItem(url: url))
    }

    @Test func secondLevelBreaksTiesOfFirst() throws {
        let items = [
            try file("a.txt", bytes: 10, modifiedDaysAgo: 1),
            try file("b.pdf", bytes: 500, modifiedDaysAgo: 2),
            try file("c.txt", bytes: 300, modifiedDaysAgo: 3),
            try file("d.pdf", bytes: 20, modifiedDaysAgo: 4),
        ]
        let criteria = [SortCriterion(.fileType, ascending: true), SortCriterion(.size, ascending: false)]
        let sorted = items.sorted(using: SortCriterion.comparators(for: criteria)).map(\.name)
        #expect(sorted == ["b.pdf", "d.pdf", "c.txt", "a.txt"])
    }

    @Test func dateDescendingThenName() throws {
        let items = [
            try file("x.txt", bytes: 1, modifiedDaysAgo: 5),
            try file("y.txt", bytes: 1, modifiedDaysAgo: 1),
        ]
        let sorted = items.sorted(using: SortCriterion.comparators(for: [SortCriterion(.dateModified)])).map(\.name)
        #expect(sorted == ["y.txt", "x.txt"])
    }

    @Test func nameIsImplicitFinalTieBreaker() {
        let comparators = SortCriterion.comparators(for: [SortCriterion(.size)])
        #expect(comparators.count == 2)
        #expect(SortKey(keyPath: comparators[1].keyPath) == .name)
    }

    @Test func tableComparatorsRoundTripToCriteria() {
        let criteria = [SortCriterion(.dateAdded, ascending: false), SortCriterion(.kind, ascending: true), SortCriterion(.name, ascending: false)]
        let roundTripped = SortCriterion.criteria(from: SortCriterion.comparators(for: criteria))
        #expect(roundTripped == criteria)
    }

    @Test func fileTypeIsLowercasedExtensionAndEmptyForFolders() throws {
        let item = try file("Report.PDF", bytes: 1, modifiedDaysAgo: 0)
        #expect(item.fileType == "pdf")
        let sub = folder.appendingPathComponent("folder.with.dots")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        #expect(FileItem(url: sub)?.fileType == "")
    }
}
