import Foundation

/// Computes the total on-disk size of folders in the background and remembers the results
/// for the rest of the session. Call from the main thread; completions run on the main thread.
final class FolderSizeService: @unchecked Sendable {
    static let shared = FolderSizeService()

    private var cache: [URL: Int64] = [:]
    private var waiting: [URL: [(Int64) -> Void]] = [:]
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()

    /// The size if it has already been computed.
    func cachedSize(of url: URL) -> Int64? {
        cache[url]
    }

    /// Delivers the folder's size, computing it first if needed.
    func size(of url: URL, completion: @escaping (Int64) -> Void) {
        if let cached = cache[url] {
            completion(cached)
            return
        }
        if waiting[url] != nil {
            waiting[url]?.append(completion)
            return
        }
        waiting[url] = [completion]
        queue.addOperation { [self] in
            let size = Self.computeSize(of: url)
            DispatchQueue.main.async { [self] in
                cache[url] = size
                waiting.removeValue(forKey: url)?.forEach { $0(size) }
            }
        }
    }

    /// Forgets all computed sizes so they are recalculated on next request.
    func invalidateAll() {
        cache.removeAll()
    }

    private static func computeSize(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: Set(keys))
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return total
    }
}
