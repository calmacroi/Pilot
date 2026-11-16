import Foundation

/// Differences between the top levels of two folders, matched by name.
struct FolderComparison {
    var onlyLeft: [URL] = []
    var onlyRight: [URL] = []
    var newerLeft: [URL] = []
    var newerRight: [URL] = []
    var identicalCount = 0

    /// Items the left side would need to copy to make the right side match it.
    var leftToRight: [URL] { onlyLeft + newerLeft }
    var rightToLeft: [URL] { onlyRight + newerRight }

    var summary: String {
        """
        \(onlyLeft.count) only on the left, \(onlyRight.count) only on the right
        \(newerLeft.count) newer on the left, \(newerRight.count) newer on the right
        \(identicalCount) identical
        """
    }
}

enum FolderComparer {
    /// Compares two listings. Files differ when their size or modification date differs;
    /// folders present on both sides count as identical (the comparison is not recursive).
    static func compare(left: [FileItem], right: [FileItem]) -> FolderComparison {
        var result = FolderComparison()
        let rightByName = Dictionary(right.map { ($0.url.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
        let leftNames = Set(left.map(\.url.lastPathComponent))

        for item in left {
            guard let other = rightByName[item.url.lastPathComponent] else {
                result.onlyLeft.append(item.url)
                continue
            }
            let sameContent = item.isDirectory && other.isDirectory
                || (item.size == other.size && abs(item.modified.timeIntervalSince(other.modified)) < 2)
            if sameContent {
                result.identicalCount += 1
            } else if item.modified >= other.modified {
                result.newerLeft.append(item.url)
            } else {
                result.newerRight.append(other.url)
            }
        }
        result.onlyRight = right.filter { !leftNames.contains($0.url.lastPathComponent) }.map(\.url)
        return result
    }
}
