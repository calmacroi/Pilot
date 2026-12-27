import Foundation

/// One entry of a folder listing, with the metadata the browser shows and sorts by.
struct FileItem: Identifiable, Hashable {
    /// Normalized file URL; unique within a listing.
    let url: URL
    /// Name as Finder would display it.
    let name: String
    /// True for folders, packages and symlinks pointing to folders.
    let isDirectory: Bool
    /// True for bundles such as `.app` that open instead of being browsed into.
    let isPackage: Bool
    /// True for dotfiles and items flagged hidden.
    let isHidden: Bool
    /// File size in bytes; zero for folders.
    let size: Int64
    /// Last content modification, or `.distantPast` when unknown.
    let modified: Date
    /// When the item was put into its folder, or `.distantPast` when unknown.
    let added: Date
    /// Creation date, or `.distantPast` when unknown.
    let created: Date
    /// Lowercased file extension; empty for folders and files without one.
    let fileType: String
    /// Localized kind, e.g. "PDF document".
    let kind: String
    /// Total size of a folder's contents, once calculated.
    var folderSize: Int64?
    /// POSIX mode, known only for items on a server.
    var permissions: UInt32?
    /// Whether an item on a server is a symbolic link.
    var isLink = false

    /// Finder color label; items on servers have none.
    var label: FileLabel?

    var id: URL { url }

    /// Size used for sorting: the calculated folder size for folders, the file size otherwise.
    var sortSize: Int64 { folderSize ?? size }

    /// Whether opening the item should navigate into it rather than launch it.
    var isBrowsable: Bool { isDirectory && !isPackage }

    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey,
        .fileSizeKey, .contentModificationDateKey, .localizedNameKey,
        .addedToDirectoryDateKey, .creationDateKey, .labelNumberKey,
    ]

    /// Reads an item from disk; a remote item is returned as it was last listed.
    init?(url rawURL: URL) {
        if rawURL.isRemote {
            guard let cached = RemoteItemCache.shared[rawURL.normalizedFileURL] else { return nil }
            self = cached
            return
        }
        guard let values = try? rawURL.resourceValues(forKeys: Set(Self.resourceKeys)) else { return nil }
        url = rawURL.normalizedFileURL
        name = values.localizedName ?? rawURL.lastPathComponent
        isHidden = values.isHidden ?? false
        isPackage = values.isPackage ?? false
        size = Int64(values.fileSize ?? 0)
        modified = values.contentModificationDate ?? .distantPast
        added = values.addedToDirectoryDate ?? .distantPast
        created = values.creationDate ?? .distantPast
        label = FileLabelStore.label(of: rawURL, number: values.labelNumber)

        if values.isSymbolicLink == true {
            let target = try? rawURL.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey])
            isDirectory = target?.isDirectory ?? false
        } else {
            isDirectory = values.isDirectory ?? false
        }
        fileType = isDirectory && !isPackage ? "" : rawURL.pathExtension.lowercased()
        kind = KindCache.shared.kind(of: rawURL, fileType: isDirectory || values.isSymbolicLink == true ? "" : fileType)
    }
}

/// Remembers the kind of files by extension; asking the system for every file makes large folders slow.
private final class KindCache: @unchecked Sendable {
    static let shared = KindCache()
    private let lock = NSLock()
    private var kinds: [String: String] = [:]

    func kind(of url: URL, fileType: String) -> String {
        if !fileType.isEmpty, let known = lock.withLock({ kinds[fileType] }) { return known }
        let kind = (try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription ?? ""
        if !fileType.isEmpty { lock.withLock { kinds[fileType] = kind } }
        return kind
    }
}

extension NSItemProvider {
    /// Drag item for a file that other apps and Pilot's drop targets read as a file URL.
    static func fileDrag(_ url: URL) -> NSItemProvider {
        let provider = NSItemProvider(object: url as NSURL)
        provider.suggestedName = url.lastPathComponent
        return provider
    }
}

extension URL {
    /// A file URL with `..` resolved and a trailing slash exactly when it is a directory,
    /// so URLs for the same item always compare equal.
    /// An empty path stays as it is: `URL(fileURLWithPath: "")` would silently become the working directory.
    /// Remote URLs keep their server and never get a trailing slash, except for the root folder.
    var normalizedFileURL: URL {
        if isRemote {
            guard var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else { return self }
            var parts: [Substring] = []
            for part in components.path.split(separator: "/") where part != "." {
                if part == ".." { _ = parts.popLast() } else { parts.append(part) }
            }
            components.path = "/" + parts.joined(separator: "/")
            components.host = components.host?.lowercased()
            return components.url ?? self
        }
        let path = standardizedFileURL.path
        return path.isEmpty ? self : URL(fileURLWithPath: path)
    }

    /// A path-based URL for file reference URLs (`file:///.file/id=…`), which Finder drags can carry.
    var resolvedFileURL: URL { isRemote ? self : (self as NSURL).filePathURL ?? self }

    /// Finder-style display name of the item.
    var displayName: String {
        guard isRemote else { return FileManager.default.displayName(atPath: path) }
        return path == "/" || path.isEmpty ? host(percentEncoded: false) ?? "Server" : lastPathComponent
    }
}
