import Foundation

/// What a transfer needs to know about an item, on disk or on a server.
struct TransferItem: Sendable {
    var url: URL
    var isDirectory: Bool
    var isSymlink: Bool
    var size: Int64
    var modified: Date
    var permissions: UInt32?
}

/// Two items competing for the same name.
struct TransferConflict: Sendable {
    let source: TransferItem
    let target: TransferItem
    var isFolderMerge: Bool { source.isDirectory && target.isDirectory }
}

enum ConflictChoice: Sendable {
    case replace, replaceOlder, merge, keepBoth, skip, stop
}

/// The user's answer to a conflict.
struct ConflictAnswer: Sendable {
    var choice: ConflictChoice
    /// Use the same choice for further conflicts of this kind.
    var appliesToAll = false
}

/// Counters a running transfer updates from any thread.
final class TransferProgress: @unchecked Sendable {
    struct Snapshot: Equatable {
        var bytes: Int64 = 0
        var totalBytes: Int64 = 0
        var files = 0
        var totalFiles = 0
        var current = ""
    }

    private let lock = NSLock()
    private var value = Snapshot()

    var snapshot: Snapshot { lock.withLock { value } }
    func update(_ change: (inout Snapshot) -> Void) { lock.withLock { change(&value) } }
}

/// File access that works the same on disk and on servers.
enum FileAccess {
    static func client(_ url: URL) async throws -> SFTPClient {
        try await RemoteSessions.shared.client(for: url)
    }

    /// The item itself (links are not followed), or nil when it doesn't exist.
    static func item(at url: URL) async throws -> TransferItem? {
        if url.isRemote {
            guard let info = try await client(url).attributes(url.path, followLinks: false) else { return nil }
            return TransferItem(url: url, attributes: info)
        }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT || errno == ENOTDIR { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let kind = info.st_mode & S_IFMT
        return TransferItem(
            url: url, isDirectory: kind == S_IFDIR, isSymlink: kind == S_IFLNK, size: Int64(info.st_size),
            modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)),
            permissions: UInt32(info.st_mode)
        )
    }

    static func children(of folder: URL) async throws -> [TransferItem] {
        if folder.isRemote {
            return try await client(folder).list(folder.path).map {
                TransferItem(url: folder.child($0.name), attributes: $0.attributes)
            }
        }
        var result: [TransferItem] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            if let item = try await item(at: folder.child(name)) { result.append(item) }
        }
        return result
    }

    static func makeDirectory(_ url: URL) async throws {
        if url.isRemote {
            try await client(url).makeDirectory(url.path)
        } else {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }
    }

    /// Moves a local item to the Trash; deletes a remote one for good, as servers have no Trash.
    static func remove(_ url: URL) async throws {
        guard url.isRemote else {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return
        }
        guard let item = try await item(at: url) else { return }
        try await removeRemote(item, using: client(url))
    }

    private static func removeRemote(_ item: TransferItem, using client: SFTPClient) async throws {
        try Task.checkCancellation()
        guard item.isDirectory else { return try await client.removeFile(item.url.path) }
        for child in try await children(of: item.url) {
            try await removeRemote(child, using: client)
        }
        try await client.removeDirectory(item.url.path)
    }

    static func rename(_ url: URL, to newName: String) async throws -> URL {
        guard url.isRemote else { return try FileOperations.rename(url, to: newName) }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { throw FileOperationError.invalidName(newName) }
        let target = url.deletingLastPathComponent().child(name).normalizedFileURL
        if target != url { try await client(url).rename(url.path, to: target.path) }
        return target
    }

    /// A free name in `folder` based on `name`, e.g. "Report 2.pdf".
    static func freeURL(for name: String, in folder: URL, copySuffix: Bool = false) async throws -> URL {
        let candidate = folder.child(name)
        guard try await item(at: candidate) != nil else { return candidate }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var index = copySuffix ? 1 : 2
        while true {
            let suffix = copySuffix ? (index == 1 ? " copy" : " copy \(index)") : " \(index)"
            let url = folder.child(ext.isEmpty ? base + suffix : "\(base)\(suffix).\(ext)")
            if try await item(at: url) == nil { return url }
            index += 1
        }
    }
}

extension TransferItem {
    init(url: URL, attributes: RemoteAttributes) {
        self.init(url: url, isDirectory: attributes.isDirectory, isSymlink: attributes.isSymlink, size: attributes.size,
                  modified: attributes.modified ?? .distantPast, permissions: attributes.permissions)
    }
}

/// Copies or moves items between folders on disk and on servers.
///
/// Files are written under a temporary name and put in place when complete, so an interrupted
/// transfer never leaves a damaged file or destroys the one it was going to replace. Local files
/// that get replaced or moved to a server end up in the Trash.
final class TransferEngine {
    private struct Stopped: Error {}

    private let isMove: Bool
    private let progress: TransferProgress
    private let resolve: @Sendable (TransferConflict) async -> ConflictAnswer
    private var fileRule: ConflictChoice?
    private var folderRule: ConflictChoice?

    init(isMove: Bool, progress: TransferProgress, resolve: @escaping @Sendable (TransferConflict) async -> ConflictAnswer) {
        self.isMove = isMove
        self.progress = progress
        self.resolve = resolve
    }

    /// Transfers `sources` into `folder`. Returns false when the user chose to stop.
    func run(_ sources: [URL], into folder: URL) async throws -> Bool {
        let folder = folder.normalizedFileURL
        let sources = sources.map(\.normalizedFileURL).filter { !isMove || $0.deletingLastPathComponent().normalizedFileURL != folder }
        for source in sources where folder.isInside(source) {
            throw FileOperationError.intoItself(source.lastPathComponent)
        }
        try await measure(sources, into: folder)
        do {
            for source in sources {
                guard let item = try await FileAccess.item(at: source) else {
                    throw SFTPError.failure("“\(source.lastPathComponent)” no longer exists.")
                }
                // Copying next to the original means duplicating it.
                let duplicates = source.deletingLastPathComponent().normalizedFileURL == folder
                let target = duplicates
                    ? try await FileAccess.freeURL(for: source.lastPathComponent, in: folder, copySuffix: true)
                    : folder.child(source.lastPathComponent)
                let isComplete = try await transfer(item, to: target)
                if isMove, isComplete, !source.isRemote, folder.isRemote {
                    try FileManager.default.trashItem(at: source, resultingItemURL: nil)
                }
            }
            return true
        } catch is Stopped {
            return false
        }
    }

    /// Transfers one item to a place whose name is already decided, e.g. by the app it was dropped on.
    func run(_ source: URL, exactlyTo target: URL) async throws {
        try await measure([source], into: target.deletingLastPathComponent())
        guard let item = try await FileAccess.item(at: source) else { throw SFTPError.noSuchFile(source.path) }
        _ = try await transfer(item, to: target)
    }

    /// Transfers single files to exact places, replacing what is there. Used for syncing.
    func run(pairs: [(source: TransferItem, target: URL)]) async throws {
        progress.update {
            $0.totalFiles = pairs.count
            $0.totalBytes = pairs.reduce(0) { $0 + $1.source.size }
        }
        for (source, target) in pairs {
            try Task.checkCancellation()
            progress.update { $0.current = source.url.lastPathComponent }
            if source.isDirectory {
                if try await FileAccess.item(at: target) == nil { try await FileAccess.makeDirectory(target) }
            } else {
                try await copyFile(source, to: target, existing: FileAccess.item(at: target))
            }
            progress.update { $0.files += 1 }
        }
    }

    private func measure(_ sources: [URL], into folder: URL) async throws {
        progress.update { $0.totalFiles = sources.count }
        // Local copies are cloned by the file system; only network transfers are worth counting.
        guard folder.isRemote || sources.contains(where: \.isRemote) else { return }
        func count(_ item: TransferItem) async throws {
            try Task.checkCancellation()
            if item.isDirectory {
                for child in try await FileAccess.children(of: item.url) { try await count(child) }
            } else {
                progress.update { $0.totalFiles += 1; $0.totalBytes += item.isSymlink ? 0 : item.size }
            }
        }
        progress.update { $0.totalFiles = 0 }
        for source in sources {
            if let item = try await FileAccess.item(at: source) { try await count(item) }
        }
    }

    /// Returns whether everything was transferred, i.e. nothing was skipped.
    private func transfer(_ item: TransferItem, to target: URL) async throws -> Bool {
        try Task.checkCancellation()
        progress.update { $0.current = item.url.lastPathComponent }
        guard let existing = try await FileAccess.item(at: target) else {
            return try await place(item, at: target, replacing: nil)
        }

        let conflict = TransferConflict(source: item, target: existing)
        switch try await choice(for: conflict) {
        case .stop:
            throw Stopped()
        case .skip:
            return false
        case .keepBoth:
            let free = try await FileAccess.freeURL(for: target.lastPathComponent, in: target.deletingLastPathComponent())
            return try await place(item, at: free, replacing: nil)
        case .replaceOlder where !item.isDirectory && item.modified <= existing.modified:
            return false
        case .merge, .replace, .replaceOlder:
            if conflict.isFolderMerge { return try await copyContents(of: item, to: target) }
            if existing.isDirectory || item.isDirectory {
                // A file can't be merged with a folder, so the old one makes room.
                guard !target.isRemote else {
                    throw SFTPError.failure("“\(target.lastPathComponent)” is a \(existing.isDirectory ? "folder" : "file") on the server. Rename or delete it first.")
                }
                try FileManager.default.trashItem(at: target, resultingItemURL: nil)
                return try await place(item, at: target, replacing: nil)
            }
            return try await place(item, at: target, replacing: existing)
        }
    }

    private func choice(for conflict: TransferConflict) async throws -> ConflictChoice {
        if let rule = conflict.isFolderMerge ? folderRule : fileRule { return rule }
        let answer = await resolve(conflict)
        try Task.checkCancellation()
        if answer.appliesToAll {
            if conflict.isFolderMerge { folderRule = answer.choice } else { fileRule = answer.choice }
        }
        return answer.choice
    }

    private func place(_ item: TransferItem, at target: URL, replacing existing: TransferItem?) async throws -> Bool {
        let isLocal = !item.url.isRemote && !target.isRemote
        if existing == nil, isLocal {
            if isMove {
                try FileManager.default.moveItem(at: item.url, to: target)
            } else {
                try FileManager.default.copyItem(at: item.url, to: target)
            }
            progress.update { $0.files += 1 }
            return true
        }
        if existing == nil, isMove, item.url.isRemote, target.isRemote, item.url.remoteKey == target.remoteKey {
            try await FileAccess.client(target).rename(item.url.path, to: target.path)
            progress.update { $0.files = $0.totalFiles; $0.bytes = $0.totalBytes }
            return true
        }
        if item.isDirectory {
            try await FileAccess.makeDirectory(target)
            return try await copyContents(of: item, to: target)
        }
        try await copyFile(item, to: target, existing: existing)
        // Originals moved to a server are trashed as a whole in `run`, once everything has arrived.
        if isMove, item.url.isRemote || !target.isRemote { try await FileAccess.remove(item.url) }
        progress.update { $0.files += 1 }
        return true
    }

    private func copyContents(of folder: TransferItem, to target: URL) async throws -> Bool {
        var isComplete = true
        for child in try await FileAccess.children(of: folder.url) {
            let done = try await transfer(child, to: target.child(child.url.lastPathComponent))
            isComplete = isComplete && done
        }
        if isMove, isComplete {
            // Only removes the folder when it is really empty.
            if folder.url.isRemote {
                try? await FileAccess.client(folder.url).removeDirectory(folder.url.path)
            } else if !target.isRemote {
                rmdir(folder.url.path)
            }
        }
        return isComplete
    }

    // MARK: Single files

    private func copyFile(_ item: TransferItem, to target: URL, existing: TransferItem?) async throws {
        let folder = target.deletingLastPathComponent()
        let temporary = folder.child(".pilot-\(UUID().uuidString.prefix(8)).part")
        do {
            if item.isSymlink {
                try await copyLink(item, to: temporary)
            } else {
                try await copyData(item, to: temporary, permissions: existing?.permissions)
            }
            try Task.checkCancellation()
            if target.isRemote {
                let client = try await FileAccess.client(target)
                if existing == nil {
                    try await client.rename(temporary.path, to: target.path)
                } else {
                    try await client.replace(target.path, with: temporary.path)
                }
            } else {
                if existing != nil { try FileManager.default.trashItem(at: target, resultingItemURL: nil) }
                try FileManager.default.moveItem(at: temporary, to: target)
            }
        } catch {
            if target.isRemote {
                // Runs detached because this task may already be cancelled.
                await Task.detached { try? await FileAccess.client(target).removeFile(temporary.path) }.value
            } else {
                unlink(temporary.path)
            }
            throw error
        }
    }

    private func copyLink(_ item: TransferItem, to target: URL) async throws {
        let destination = item.url.isRemote
            ? try await FileAccess.client(item.url).readLink(item.url.path)
            : try FileManager.default.destinationOfSymbolicLink(atPath: item.url.path)
        if target.isRemote {
            try await FileAccess.client(target).makeLink(at: target.path, to: destination)
        } else {
            try FileManager.default.createSymbolicLink(atPath: target.path, withDestinationPath: destination)
        }
    }

    private func copyData(_ item: TransferItem, to target: URL, permissions: UInt32?) async throws {
        let progress = progress
        let count: @Sendable (Int) -> Void = { bytes in progress.update { $0.bytes += Int64(bytes) } }
        let mode = permissions ?? item.permissions
        switch (item.url.isRemote, target.isRemote) {
        case (false, false):
            try FileManager.default.copyItem(at: item.url, to: target)
        case (false, true):
            let client = try await FileAccess.client(target)
            try await client.upload(item.url, to: target.path, progress: count)
            // Not every server allows changing these; the content is what matters.
            try? await client.setAttributes(target.path, permissions: mode, modified: item.modified)
        case (true, false):
            try await FileAccess.client(item.url).download(item.url.path, to: target, progress: count)
            // Never take over set-uid and similar bits from a server.
            let safeMode = Int((mode ?? 0o644) & 0o777) | 0o600
            try FileManager.default.setAttributes([.modificationDate: item.modified, .posixPermissions: safeMode], ofItemAtPath: target.path)
        case (true, true):
            let local = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: local) }
            try await FileAccess.client(item.url).download(item.url.path, to: local)
            let client = try await FileAccess.client(target)
            try await client.upload(local, to: target.path, progress: count)
            try? await client.setAttributes(target.path, permissions: mode, modified: item.modified)
        }
    }
}
