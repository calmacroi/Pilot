import Foundation

/// An attribute files can be sorted by.
enum SortKey: String, CaseIterable, Codable, Identifiable {
    case name
    case dateAdded
    case dateModified
    case dateCreated
    case kind
    case fileType
    case size

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: "Name"
        case .dateAdded: "Date Added"
        case .dateModified: "Date Modified"
        case .dateCreated: "Date Created"
        case .kind: "Kind"
        case .fileType: "File Type"
        case .size: "Size"
        }
    }

    /// Direction a key starts in when added: newest and largest first for dates and size.
    var defaultAscending: Bool {
        switch self {
        case .name, .kind, .fileType: true
        case .dateAdded, .dateModified, .dateCreated, .size: false
        }
    }

    /// Labels for the two directions, e.g. "Newest First" / "Oldest First".
    var directionTitles: (ascending: String, descending: String) {
        switch self {
        case .name, .kind, .fileType: ("A to Z", "Z to A")
        case .dateAdded, .dateModified, .dateCreated: ("Oldest First", "Newest First")
        case .size: ("Smallest First", "Largest First")
        }
    }

    func comparator(ascending: Bool) -> KeyPathComparator<FileItem> {
        let order: SortOrder = ascending ? .forward : .reverse
        switch self {
        case .name: return KeyPathComparator(\FileItem.name, comparator: .localizedStandard, order: order)
        case .dateAdded: return KeyPathComparator(\FileItem.added, order: order)
        case .dateModified: return KeyPathComparator(\FileItem.modified, order: order)
        case .dateCreated: return KeyPathComparator(\FileItem.created, order: order)
        case .kind: return KeyPathComparator(\FileItem.kind, comparator: .localizedStandard, order: order)
        case .fileType: return KeyPathComparator(\FileItem.fileType, comparator: .localizedStandard, order: order)
        case .size: return KeyPathComparator(\FileItem.sortSize, order: order)
        }
    }

    /// The key a table column's comparator sorts by.
    init?(keyPath: PartialKeyPath<FileItem>) {
        switch keyPath {
        case \FileItem.name: self = .name
        case \FileItem.added: self = .dateAdded
        case \FileItem.modified: self = .dateModified
        case \FileItem.created: self = .dateCreated
        case \FileItem.kind: self = .kind
        case \FileItem.fileType: self = .fileType
        case \FileItem.sortSize: self = .size
        default: return nil
        }
    }
}

/// One level of a multi-level sort.
struct SortCriterion: Codable, Hashable, Identifiable {
    var key: SortKey
    var ascending: Bool

    var id: SortKey { key }

    init(_ key: SortKey, ascending: Bool? = nil) {
        self.key = key
        self.ascending = ascending ?? key.defaultAscending
    }

    static let defaultOrder = [SortCriterion(.name)]

    /// Comparators in priority order, with name appended as the final tie-breaker.
    static func comparators(for criteria: [SortCriterion]) -> [KeyPathComparator<FileItem>] {
        var comparators = criteria.map { $0.key.comparator(ascending: $0.ascending) }
        if !criteria.contains(where: { $0.key == .name }) {
            comparators.append(SortKey.name.comparator(ascending: true))
        }
        return comparators
    }

    /// Criteria from table comparators (e.g. after a column header click), dropping duplicates.
    static func criteria(from comparators: [KeyPathComparator<FileItem>]) -> [SortCriterion] {
        var result: [SortCriterion] = []
        for comparator in comparators {
            guard let key = SortKey(keyPath: comparator.keyPath),
                  !result.contains(where: { $0.key == key }) else { continue }
            result.append(SortCriterion(key, ascending: comparator.order == .forward))
        }
        return result
    }
}
