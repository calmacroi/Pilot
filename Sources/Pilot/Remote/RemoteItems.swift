import Foundation
import UniformTypeIdentifiers

extension URL {
    /// Whether the URL points to a file on an SFTP server.
    var isRemote: Bool { scheme == "sftp" }

    /// How the location is shown and typed in the path field: a path, or the whole address on servers.
    var typedPath: String { isRemote ? absoluteString.removingPercentEncoding ?? absoluteString : path }

    /// Reads a typed `sftp://` address, in which special characters aren't encoded.
    init?(typedAddress text: String) {
        guard text.lowercased().hasPrefix("sftp://") else { return nil }
        let rest = text.dropFirst(7)
        let slash = rest.firstIndex(of: "/") ?? rest.endIndex
        guard let server = URL(string: "sftp://" + rest[..<slash]), let login = RemoteConnection(url: server), login.problem == nil else { return nil }
        self = login.url(path: slash == rest.endIndex ? "/" : String(rest[slash...]))
    }

    /// Connection key of a remote URL.
    var remoteKey: String { RemoteConnection(url: self)?.key ?? "" }

    /// Whether this is `folder` or something inside it, on the same disk or server.
    func isInside(_ folder: URL) -> Bool {
        guard isRemote == folder.isRemote, !isRemote || remoteKey == folder.remoteKey else { return false }
        let parent = folder.path == "/" ? "/" : folder.path + "/"
        return path == folder.path || path.hasPrefix(parent)
    }

    /// An item in this folder. Never looks at the disk, unlike `appendingPathComponent(_:)`.
    func child(_ name: String) -> URL { appendingPathComponent(name, isDirectory: false) }
}

/// Last seen metadata of remote items, so views can show them without asking the server again.
final class RemoteItemCache: @unchecked Sendable {
    static let shared = RemoteItemCache()
    private let lock = NSLock()
    private var items: [URL: FileItem] = [:]

    subscript(url: URL) -> FileItem? { lock.withLock { items[url] } }

    func store(_ new: [FileItem]) {
        lock.withLock { new.forEach { items[$0.url] = $0 } }
    }

    func removeAll(forKey key: String) {
        lock.withLock { items = items.filter { $0.key.remoteKey != key } }
    }
}

extension RemoteSessions {
    /// Contents of a remote folder.
    func items(in folder: URL, showHidden: Bool) async throws -> [FileItem] {
        let client = try await client(for: folder)
        let entries = try await client.list(folder.path)
        let items = entries
            .filter { showHidden || !$0.name.hasPrefix(".") }
            .map { FileItem(remote: $0, in: folder) }
        RemoteItemCache.shared.store(items)
        return items
    }
}

extension FileItem {
    /// An item listed by a server.
    init(remote entry: RemoteEntry, in folder: URL) {
        url = folder.child(entry.name).normalizedFileURL
        name = entry.name
        isDirectory = entry.attributes.isDirectory || entry.linksToDirectory
        isPackage = false
        isHidden = entry.name.hasPrefix(".")
        size = isDirectory ? 0 : entry.attributes.size
        modified = entry.attributes.modified ?? .distantPast
        added = .distantPast
        created = .distantPast
        fileType = isDirectory ? "" : (entry.name as NSString).pathExtension.lowercased()
        kind = isDirectory ? "Folder" : UTType(filenameExtension: fileType)?.localizedDescription ?? "Document"
        permissions = entry.attributes.permissions
        isLink = entry.attributes.isSymlink
    }
}
