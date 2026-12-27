import Foundation

struct SyncOptions: Equatable {
    enum Direction: String, CaseIterable, Identifiable {
        case leftToRight = "Left → Right"
        case rightToLeft = "Right → Left"
        case both = "Both Ways"
        var id: String { rawValue }
    }

    var direction = Direction.leftToRight
    /// Remove items from the receiving side that the other side doesn't have. One-way only.
    var deletesExtras = false
    var includesHidden = false
    /// Ignore dates, for servers with unreliable clocks.
    var comparesSizeOnly = false
}

/// One step of a planned sync.
struct SyncAction: Identifiable {
    enum Kind { case add, update, delete }

    let kind: Kind
    /// Path below the synced folders.
    let path: String
    /// Whether the change happens in the right folder.
    let changesRight: Bool
    /// What gets copied; nil for deletions.
    let source: TransferItem?
    let target: URL
    /// Set when the step would overwrite a newer file.
    let replacesNewer: Bool
    var isEnabled: Bool

    var id: String { (changesRight ? "R" : "L") + path }
}

/// Compares two folder trees, on disk or on servers, and brings them in line.
enum FolderSync {
    /// File systems and servers store dates with different precision.
    private static let dateTolerance: TimeInterval = 2

    static func plan(left: URL, right: URL, options: SyncOptions) async throws -> [SyncAction] {
        guard !left.isInside(right), !right.isInside(left) else {
            throw SFTPError.failure("Choose two folders that don't contain each other.")
        }
        var actions: [SyncAction] = []
        try await compare(left: left, right: right, path: "", options: options, into: &actions)
        return actions
    }

    private static func compare(left: URL, right: URL, path: String, options: SyncOptions, into actions: inout [SyncAction]) async throws {
        try Task.checkCancellation()
        async let leftItems = children(of: left, options)
        async let rightItems = children(of: right, options)
        let (ours, theirs) = try await (leftItems, rightItems)

        for name in Set(ours.keys).union(theirs.keys).sorted() {
            let itemPath = path.isEmpty ? name : path + "/" + name
            switch (ours[name], theirs[name]) {
            case (let item?, nil):
                try await missing(item, name, itemPath, from: left, to: right, toRight: true, options, &actions)
            case (nil, let item?):
                try await missing(item, name, itemPath, from: right, to: left, toRight: false, options, &actions)
            case (let mine?, let other?):
                if mine.isDirectory, other.isDirectory {
                    try await compare(left: mine.url, right: other.url, path: itemPath, options: options, into: &actions)
                } else if !mine.isDirectory, !other.isDirectory, !mine.isSymlink, !other.isSymlink {
                    if let action = update(mine, other, itemPath, options) { actions.append(action) }
                }
            case (nil, nil):
                break
            }
        }
    }

    private static func missing(
        _ item: TransferItem, _ name: String, _ path: String, from: URL, to: URL, toRight: Bool,
        _ options: SyncOptions, _ actions: inout [SyncAction]
    ) async throws {
        let copies = options.direction == .both || (options.direction == .leftToRight) == toRight
        guard copies else {
            if options.deletesExtras {
                actions.append(SyncAction(kind: .delete, path: path, changesRight: !toRight, source: nil, target: item.url,
                                          replacesNewer: false, isEnabled: true))
            }
            return
        }
        let target = to.child(name)
        actions.append(SyncAction(kind: .add, path: path, changesRight: toRight, source: item, target: target,
                                  replacesNewer: false, isEnabled: true))
        guard item.isDirectory else { return }
        for (childName, child) in try await children(of: item.url, options).sorted(by: { $0.key < $1.key }) {
            try await missing(child, childName, path + "/" + childName, from: item.url, to: target, toRight: toRight, options, &actions)
        }
    }

    private static func update(_ left: TransferItem, _ right: TransferItem, _ path: String, _ options: SyncOptions) -> SyncAction? {
        let age = left.modified.timeIntervalSince(right.modified)
        let sameDate = options.comparesSizeOnly || abs(age) <= dateTolerance
        guard left.size != right.size || !sameDate else { return nil }
        let toRight: Bool
        switch options.direction {
        case .leftToRight: toRight = true
        case .rightToLeft: toRight = false
        case .both:
            // Same date but different content: there is no telling which one is right.
            guard abs(age) > dateTolerance else { return nil }
            toRight = age > 0
        }
        let replacesNewer = toRight ? age < -dateTolerance : age > dateTolerance
        return SyncAction(kind: .update, path: path, changesRight: toRight, source: toRight ? left : right,
                          target: toRight ? right.url : left.url, replacesNewer: replacesNewer, isEnabled: !replacesNewer)
    }

    private static func children(of folder: URL, _ options: SyncOptions) async throws -> [String: TransferItem] {
        let items = try await FileAccess.children(of: folder)
            .filter { options.includesHidden || !$0.url.lastPathComponent.hasPrefix(".") }
        return Dictionary(items.map { ($0.url.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Carries out the enabled steps. Deletions come last, after everything was copied successfully.
    static func apply(_ actions: [SyncAction], progress: TransferProgress) async throws {
        let enabled = actions.filter(\.isEnabled)
        // A folder left out by the user also leaves out what is inside it.
        let skippedFolders = actions.filter { !$0.isEnabled && $0.source?.isDirectory == true }.map { $0.target }
        let copies = enabled.compactMap { action -> (source: TransferItem, target: URL)? in
            guard let source = action.source, !skippedFolders.contains(where: { action.target.isInside($0) }) else { return nil }
            return (source, action.target)
        }
        let engine = TransferEngine(isMove: false, progress: progress) { _ in ConflictAnswer(choice: .skip) }
        try await engine.run(pairs: copies)
        for action in enabled where action.kind == .delete {
            try Task.checkCancellation()
            progress.update { $0.current = action.path }
            try await FileAccess.remove(action.target)
        }
    }
}
