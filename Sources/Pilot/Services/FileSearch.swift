import Foundation

/// Searches a folder and everything below it by name, on disk or on a server.
enum FileSearch {
    static let limit = 2000

    /// Matches as they are found. Folders that can't be read are passed over.
    static func results(for text: String, in folder: URL, includesHidden: Bool) -> AsyncStream<FileItem> {
        AsyncStream { continuation in
            let task = Task.detached {
                var found = 0
                var waiting = [folder]
                while !waiting.isEmpty, !Task.isCancelled, found < limit {
                    let current = waiting.removeFirst()
                    guard let items = try? await contents(of: current, includesHidden: includesHidden) else { continue }
                    for item in items {
                        if matches(item.url.lastPathComponent, text), found < limit {
                            continuation.yield(item)
                            found += 1
                        }
                        if item.isBrowsable, !isLink(item.url) { waiting.append(item.url) }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// `*` and `?` work as wildcards for the whole name; otherwise the text may appear anywhere in it.
    static func matches(_ name: String, _ text: String) -> Bool {
        if text.contains(where: { "*?".contains($0) }) {
            return NSPredicate(format: "SELF LIKE[cd] %@", text).evaluate(with: name)
        }
        return name.localizedStandardContains(text)
    }

    private static func contents(of folder: URL, includesHidden: Bool) async throws -> [FileItem] {
        if folder.isRemote { return try await RemoteSessions.shared.items(in: folder, showHidden: includesHidden) }
        return try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: FileItem.resourceKeys, options: includesHidden ? [] : [.skipsHiddenFiles]
        ).compactMap(FileItem.init(url:))
    }

    /// Links could lead in circles.
    private static func isLink(_ url: URL) -> Bool {
        if url.isRemote { return RemoteItemCache.shared[url]?.isLink ?? false }
        return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
    }
}
