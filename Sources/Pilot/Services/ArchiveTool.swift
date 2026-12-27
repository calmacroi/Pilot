import Foundation

/// Creates and unpacks archives with the system's `tar`, which also handles zip, 7z and others.
enum ArchiveTool {
    enum Format: String, CaseIterable, Identifiable {
        case zip = "zip"
        case tarGzip = "tar.gz"
        case tarXz = "tar.xz"
        var id: String { rawValue }
        var title: String { "." + rawValue }
    }

    private static let extensions = ["zip", "tar", "tgz", "tar.gz", "tbz", "tbz2", "tar.bz2", "txz", "tar.xz", "7z", "rar"]

    static func isArchive(_ url: URL) -> Bool { suffix(of: url) != nil }

    private static func suffix(of url: URL) -> String? {
        let name = url.lastPathComponent.lowercased()
        return extensions.filter { name.hasSuffix("." + $0) }.max { $0.count < $1.count }
    }

    /// Packs items of one folder into a new archive next to them and returns its URL.
    static func compress(_ items: [URL], format: Format) async throws -> URL {
        guard let first = items.first else { throw CocoaError(.fileNoSuchFile) }
        let folder = first.deletingLastPathComponent()
        let base = items.count == 1 ? first.lastPathComponent : "Archive"
        let target = try await FileAccess.freeURL(for: "\(base).\(format.rawValue)", in: folder)
        let temporary = folder.child(".pilot-\(UUID().uuidString.prefix(8)).\(format.rawValue)")
        defer { unlink(temporary.path) }
        try await run(["--no-mac-metadata", "-a", "-cf", temporary.path, "-C", folder.path, "--"] + items.map(\.lastPathComponent))
        try FileManager.default.moveItem(at: temporary, to: target)
        return target.normalizedFileURL
    }

    /// Unpacks an archive next to itself and returns what it created: the single item it contains,
    /// or a folder named after the archive.
    static func extract(_ archive: URL) async throws -> URL {
        let fm = FileManager.default
        let folder = archive.deletingLastPathComponent()
        let temporary = folder.child(".pilot-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: temporary, withIntermediateDirectories: false)
        do {
            // Without -P, tar refuses absolute paths, ".." and writing through links.
            try await run(["-xf", archive.path, "-C", temporary.path])
            let contents = try fm.contentsOfDirectory(atPath: temporary.path).filter { $0 != "__MACOSX" && $0 != ".DS_Store" }
            let result: URL
            if contents.count == 1 {
                result = try await FileAccess.freeURL(for: contents[0], in: folder)
                try fm.moveItem(at: temporary.child(contents[0]), to: result)
                try fm.removeItem(at: temporary)
            } else {
                let name = String(archive.lastPathComponent.dropLast((suffix(of: archive)?.count ?? -1) + 1))
                result = try await FileAccess.freeURL(for: name, in: folder)
                try fm.moveItem(at: temporary, to: result)
            }
            return result.normalizedFileURL
        } catch {
            try? fm.removeItem(at: temporary)
            throw error
        }
    }

    private static func run(_ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        // Apps started from the Dock have no locale, which would break names with umlauts.
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "en_US.UTF-8"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        let message = try await withTaskCancellationHandler {
            try await Task.detached {
                try process.run()
                let output = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return String(decoding: output, as: UTF8.self)
            }.value
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            let reason = message.split(separator: "\n").first.map { $0.replacingOccurrences(of: "tar: ", with: "") }
            throw SFTPError.failure(reason ?? "The archive couldn't be processed.")
        }
    }
}
