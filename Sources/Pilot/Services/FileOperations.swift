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

/// Small changes to files on disk.
enum FileOperations {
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

    /// Files, on disk or on servers, currently on the pasteboard and whether they were cut in Pilot.
    func read() -> (urls: [URL], isCut: Bool) {
        (DragPasteboard.urls(from: pasteboard), cutChangeCount == pasteboard.changeCount)
    }

    /// Whether there is anything to paste.
    var hasFiles: Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pasteboard.string(forType: .URL)?.hasPrefix("sftp://") == true
    }

    /// Forgets a pending cut, e.g. after the move has been done.
    func clearCut() {
        cutChangeCount = nil
    }
}
