import AppKit
import Observation

/// One file listing: the folder it shows, its history, selection and sort order.
@Observable
final class PaneModel: Identifiable {
    let id = UUID()

    /// The folder currently shown.
    private(set) var url: URL
    /// The folder's contents in display order.
    private(set) var items: [FileItem] = []
    /// Why the folder could not be read, if it couldn't.
    private(set) var errorMessage: String?
    /// Free space on the folder's volume, in bytes.
    private(set) var availableCapacity: Int64?
    private(set) var backStack: [URL] = []
    private(set) var forwardStack: [URL] = []

    var selection: Set<FileItem.ID> = []
    /// Sort levels, highest priority first. New panes start with the last order the user chose.
    var sortCriteria: [SortCriterion] {
        didSet {
            guard sortCriteria != oldValue else { return }
            settings.defaultSortCriteria = sortCriteria
            applySort()
        }
    }

    /// Makes `key` the highest-priority sort level, keeping the others below it in their order.
    func makePrimarySort(_ key: SortKey) {
        let existing = sortCriteria.first { $0.key == key } ?? SortCriterion(key)
        sortCriteria = [existing] + sortCriteria.filter { $0.key != key }
    }

    func reversePrimarySort() {
        guard !sortCriteria.isEmpty else { return }
        sortCriteria[0].ascending.toggle()
    }

    /// The sort as table comparators; setting it (e.g. by clicking a column header) updates `sortCriteria`.
    var sortOrder: [KeyPathComparator<FileItem>] {
        get { SortCriterion.comparators(for: sortCriteria) }
        set {
            let criteria = SortCriterion.criteria(from: newValue)
            if !criteria.isEmpty { sortCriteria = criteria }
        }
    }
    /// The item shown in Quick Look, if the panel is open.
    var quickLookURL: URL?
    var viewMode: ViewMode {
        didSet {
            settings.defaultViewMode = viewMode
            if viewMode == .columns { columnRoot = url }
        }
    }
    /// The leftmost folder in column view; columns run from here down to `url`.
    private(set) var columnRoot: URL
    /// Only items whose name contains this text are shown; cleared when changing folder.
    var filterText = "" {
        didSet { if filterText != oldValue { applySort() } }
    }

    /// Bumped when a folder shown as a column (other than the current one) changes on disk,
    /// so column views re-read it.
    private(set) var columnListingVersion = 0

    @ObservationIgnored private var isSortScheduled = false
    @ObservationIgnored private var columnWatchers: [URL: DirectoryWatcher] = [:]

    @ObservationIgnored private var listingCache: [URL: [FileItem]] = [:]
    @ObservationIgnored private var unsortedItems: [FileItem] = []
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private let settings: AppSettings

    init(url: URL, settings: AppSettings = .shared) {
        let start = url.normalizedFileURL
        self.url = start
        self.settings = settings
        columnRoot = start
        viewMode = settings.defaultViewMode
        sortCriteria = settings.defaultSortCriteria
        load()
    }

    var title: String { url.displayName }
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { url.path != "/" }
    var selectedItems: [FileItem] { items.filter { selection.contains($0.id) } }
    var selectedURLs: [URL] { selectedItems.map(\.url) }

    /// Folders shown as columns, from `columnRoot` down to the current folder.
    var columnFolders: [URL] {
        var chain: [URL] = []
        var current = url
        while true {
            chain.insert(current, at: 0)
            guard current != columnRoot, current.path != "/" else { break }
            current = current.deletingLastPathComponent().normalizedFileURL
        }
        return chain
    }

    /// The selected folder whose contents column view previews to the right.
    var previewFolder: URL? {
        guard selection.count == 1, let item = items.first(where: { selection.contains($0.id) }),
              item.isBrowsable else { return nil }
        return item.url
    }

    /// Contents of any folder, sorted and filtered like this pane, kept current while shown.
    /// Used for column view.
    func listing(of folder: URL) -> [FileItem] {
        if folder == url { return items }
        _ = columnListingVersion
        watchColumn(folder)
        if let cached = listingCache[folder] { return cached }
        let listing = arrange((try? readFolder(folder)) ?? [])
        listingCache[folder] = listing
        return listing
    }

    private func watchColumn(_ folder: URL) {
        guard columnWatchers[folder] == nil else { return }
        columnWatchers[folder] = DirectoryWatcher(url: folder) { [weak self] in
            self?.listingCache[folder] = nil
            self?.columnListingVersion += 1
        }
    }

    /// Stops watching folders that are no longer shown as columns.
    private func pruneColumnWatchers() {
        let shown = Set(columnFolders + [previewFolder].compactMap { $0 })
        for folder in columnWatchers.keys where !shown.contains(folder) {
            columnWatchers[folder] = nil
        }
    }

    /// Shows another folder. Column view moves within its columns without recording history.
    func navigate(to target: URL, recordHistory: Bool = true) {
        let target = target.normalizedFileURL
        guard target != url else { return }
        if recordHistory {
            backStack.append(url)
            forwardStack.removeAll()
        }
        show(target)
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(url)
        show(previous)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(url)
        show(next)
    }

    /// Shows the enclosing folder with the folder we came from selected.
    func goUp() {
        guard canGoUp else { return }
        let child = url
        navigate(to: url.deletingLastPathComponent())
        selection = [child]
    }

    /// Re-reads the folder from disk.
    func reload() {
        load()
    }

    /// Re-applies sort order and the folders-on-top preference without touching the disk.
    func applySort() {
        listingCache.removeAll()
        let arranged = arrange(unsortedItems)
        let filter = filterText.trimmingCharacters(in: .whitespaces)
        items = filter.isEmpty ? arranged : arranged.filter { $0.name.localizedCaseInsensitiveContains(filter) }
    }

    /// Starts calculating the size of every subfolder; the list updates as results arrive.
    func requestFolderSizes() {
        for item in unsortedItems where item.isBrowsable && item.folderSize == nil {
            let url = item.url
            FolderSizeService.shared.size(of: url) { [weak self] size in
                self?.setFolderSize(size, for: url)
            }
        }
    }

    private func setFolderSize(_ size: Int64, for folder: URL) {
        guard let index = unsortedItems.firstIndex(where: { $0.url == folder }),
              unsortedItems[index].folderSize != size else { return }
        unsortedItems[index].folderSize = size
        guard !isSortScheduled else { return }
        isSortScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.isSortScheduled = false
            self?.applySort()
        }
    }

    private func arrange(_ unsorted: [FileItem]) -> [FileItem] {
        let sorted = unsorted.sorted(using: sortOrder)
        return settings.foldersOnTop
            ? sorted.filter(\.isBrowsable) + sorted.filter { !$0.isBrowsable }
            : sorted
    }

    private func readFolder(_ folder: URL) throws -> [FileItem] {
        try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: FileItem.resourceKeys,
            options: settings.showHidden ? [] : [.skipsHiddenFiles]
        ).compactMap(FileItem.init(url:))
    }

    private func show(_ target: URL) {
        url = target
        selection = []
        quickLookURL = nil
        filterText = ""
        SidebarStore.shared.recordVisit(target)
        let rootPath = columnRoot.path == "/" ? "/" : columnRoot.path + "/"
        if target != columnRoot, !target.path.hasPrefix(rootPath) {
            columnRoot = target
        }
        load()
    }

    private func load() {
        do {
            unsortedItems = try readFolder(url)
            errorMessage = nil
            if settings.calculateFolderSizes {
                for index in unsortedItems.indices where unsortedItems[index].isBrowsable {
                    unsortedItems[index].folderSize = FolderSizeService.shared.cachedSize(of: unsortedItems[index].url)
                }
                requestFolderSizes()
            }
        } catch {
            unsortedItems = []
            errorMessage = error.localizedDescription
        }
        let volumeValues = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        availableCapacity = volumeValues?.volumeAvailableCapacityForImportantUsage
        applySort()

        let visible = Set(items.map(\.id))
        if !selection.isSubset(of: visible) {
            selection.formIntersection(visible)
        }
        watchCurrentFolder()
        pruneColumnWatchers()
    }

    private func watchCurrentFolder() {
        guard watcher?.url != url else { return }
        watcher = DirectoryWatcher(url: url) { [weak self] in self?.load() }
    }
}
