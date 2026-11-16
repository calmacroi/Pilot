import AppKit

enum FileOperationError: LocalizedError {
    case intoItself(String)
    case invalidName(String)

    var errorDescription: String? {
        switch self {
        case .intoItself(let name): "“\(name)” can't be copied or moved into itself."
        case .invalidName(let name): "“\(name)” is not a valid name."
        }
    }
}

/// File system mutations used by the browser. All methods are synchronous and may be slow
/// for large items, so callers run copies and moves off the main thread.
enum FileOperations {
    /// Copies items into `folder`, adding " copy" suffixes instead of overwriting.
    static func copy(_ sources: [URL], to folder: URL) throws {
        for source in sources {
            try ensureNotIntoItself(source, folder)
            let destination = uniqueDestination(for: source.lastPathComponent, in: folder, style: .copy)
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    /// Moves items into `folder`; items already there are left alone, name clashes get a counter.
    static func move(_ sources: [URL], to folder: URL) throws {
        for source in sources where source.deletingLastPathComponent().path != folder.path {
            try ensureNotIntoItself(source, folder)
            let destination = uniqueDestination(for: source.lastPathComponent, in: folder, style: .counter)
            try FileManager.default.moveItem(at: source, to: destination)
        }
    }

    /// Copies items into `folder`, moving any same-named item there to the Trash first.
    static func copyReplacing(_ sources: [URL], to folder: URL) throws {
        for source in sources {
            try ensureNotIntoItself(source, folder)
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
            }
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    /// Duplicates items next to themselves.
    static func duplicate(_ sources: [URL]) throws {
        for source in sources {
            try copy([source], to: source.deletingLastPathComponent())
        }
    }

    /// Moves items to the Trash.
    static func trash(_ urls: [URL]) throws {
        for url in urls {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    /// Creates an "untitled folder" in `folder` and returns its URL.
    static func createFolder(in folder: URL) throws -> URL {
        let url = uniqueDestination(for: "untitled folder", in: folder, style: .counter)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url.normalizedFileURL
    }

    /// Renames an item in place and returns its new URL.
    static func rename(_ url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed != ".", trimmed != ".." else {
            throw FileOperationError.invalidName(newName)
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        guard destination.path != url.path else { return url }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination.normalizedFileURL
    }

    private enum NamingStyle { case copy, counter }

    private static func uniqueDestination(for name: String, in folder: URL, style: NamingStyle) -> URL {
        let fileManager = FileManager.default
        let candidate = folder.appendingPathComponent(name)
        guard fileManager.fileExists(atPath: candidate.path) else { return candidate }

        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var index = style == .copy ? 1 : 2
        while true {
            let suffix: String
            switch style {
            case .copy: suffix = index == 1 ? " copy" : " copy \(index)"
            case .counter: suffix = " \(index)"
            }
            let newName = ext.isEmpty ? base + suffix : "\(base)\(suffix).\(ext)"
            let url = folder.appendingPathComponent(newName)
            if !fileManager.fileExists(atPath: url.path) { return url }
            index += 1
        }
    }

    private static func ensureNotIntoItself(_ source: URL, _ folder: URL) throws {
        let sourcePath = source.standardizedFileURL.path
        let folderPath = folder.standardizedFileURL.path
        if folderPath == sourcePath || folderPath.hasPrefix(sourcePath + "/") {
            throw FileOperationError.intoItself(source.lastPathComponent)
        }
    }
}

/// Bridges the system pasteboard with Pilot's cut & paste, which Finder itself lacks.
final class FileClipboard {
    static let shared = FileClipboard()

    private var cutChangeCount: Int?
    private var pasteboard: NSPasteboard { .general }

    /// Puts file URLs on the pasteboard; `cut` makes the next paste in Pilot a move.
    func write(_ urls: [URL], cut: Bool) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        cutChangeCount = cut ? pasteboard.changeCount : nil
    }

    /// File URLs currently on the pasteboard and whether they were cut in Pilot.
    func read() -> (urls: [URL], isCut: Bool) {
        let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return (urls, cutChangeCount == pasteboard.changeCount)
    }

    /// Whether there is anything to paste.
    var hasFiles: Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    /// Forgets a pending cut, e.g. after the move has been done.
    func clearCut() {
        cutChangeCount = nil
    }
}
