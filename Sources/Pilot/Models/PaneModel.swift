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
    /// Sort levels of the current folder, highest priority first. Changing them is remembered for this folder.
    var sortCriteria: [SortCriterion] {
        get { currentSort }
        set {
            guard newValue != currentSort, !newValue.isEmpty else { return }
            FolderSortStore.set(newValue, for: url)
            refreshSort()
        }
    }
    private var currentSort: [SortCriterion]
    /// Whether the current folder has its own order instead of following the default.
    private(set) var hasOwnSort = false

    /// Makes the current folder follow the default order again.
    func useDefaultSort() {
        FolderSortStore.set(nil, for: url)
        refreshSort()
    }

    /// Makes this order the one of every folder that has none of its own.
    func makeSortDefault() {
        settings.defaultSortCriteria = currentSort
        FolderSortStore.set(nil, for: url)
        refreshSort()
    }

    /// Whether the current folder's hidden files are shown. Changing it is remembered for this folder.
    var showsHidden: Bool {
        get { currentShowsHidden }
        set {
            guard newValue != currentShowsHidden else { return }
            HiddenFilesStore.set(newValue, for: url)
            // Panes of a browser have been reloaded by the change already.
            if currentShowsHidden != newValue { reload() }
        }
    }
    private var currentShowsHidden: Bool
    /// Whether the current folder has its own choice about hidden files instead of following the default.
    private(set) var hasOwnShowsHidden = false

    /// Makes the current folder follow the default for hidden files again.
    func useDefaultShowsHidden() {
        HiddenFilesStore.set(nil, for: url)
        if hasOwnShowsHidden { reload() }
    }

    /// Whether the folder is visible in this pane, as the current one or a column.
    func isShowing(_ folder: URL) -> Bool {
        folder == url || (viewMode == .columns && (columnFolders.contains(folder) || previewFolder == folder))
    }

    private func readShowsHidden() {
        let own = HiddenFilesStore.choice(for: url)
        if hasOwnShowsHidden != (own != nil) { hasOwnShowsHidden = own != nil }
        let shows = own ?? settings.showHidden
        if currentShowsHidden != shows { currentShowsHidden = shows }
    }

    /// Applies sort orders changed elsewhere, e.g. in another pane showing the same folder.
    func refreshSort() {
        readSort()
        applySort()
    }

    private func readSort() {
        let own = FolderSortStore.order(for: url)
        let order = own ?? settings.defaultSortCriteria
        if hasOwnSort != (own != nil) { hasOwnSort = own != nil }
        if currentSort != order { currentSort = order }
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

    /// Remote folders being fetched right now.
    private(set) var loadingFolders: Set<URL> = []
    /// Called with the previous and the new folder after a deliberate change of folder.
    @ObservationIgnored var onNavigate: ((URL, URL) -> Void)?
    /// The view that shows the current folder, for giving it keyboard focus.
    @ObservationIgnored weak var focusView: NSView?

    @ObservationIgnored private var remoteListings: [URL: [FileItem]] = [:]
    /// Identifies the latest request per folder, so late answers to older ones are ignored.
    @ObservationIgnored private var requests: [URL: UUID] = [:]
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
        currentSort = settings.defaultSortCriteria
        currentShowsHidden = settings.showHidden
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
        if folder.isRemote {
            guard let listing = remoteListings[folder] else {
                // This runs while views update, when nothing observable may change.
                DispatchQueue.main.async { [weak self] in
                    guard let self, remoteListings[folder] == nil, requests[folder] == nil else { return }
                    fetch(folder)
                }
                return []
            }
            return arrange(listing, in: folder)
        }
        watchColumn(folder)
        if let cached = listingCache[folder] { return cached }
        let listing = arrange((try? readFolder(folder)) ?? [], in: folder)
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

    func isLoading(_ folder: URL) -> Bool { loadingFolders.contains(folder) }

    /// What Quick Look can page through: the selection, or the downloaded copy of a server file.
    var quickLookItems: [URL] {
        url.isRemote ? [quickLookURL].compactMap { $0 } : selectedURLs
    }

    /// Moves keyboard focus to the pane's file list, unless the user is typing somewhere.
    func takeFocus() {
        guard let focusView, let window = focusView.window, !(window.firstResponder is NSText) else { return }
        window.makeFirstResponder(focusView)
    }

    /// Shows another folder. Column view moves within its columns without recording history.
    func navigate(to target: URL, recordHistory: Bool = true) {
        let target = target.normalizedFileURL
        guard target != url else { return }
        let previous = url
        if recordHistory {
            backStack.append(url)
            forwardStack.removeAll()
        }
        show(target)
        onNavigate?(previous, target)
    }

    /// Shows a folder picked in the sidebar: in column view it becomes the first column,
    /// even if it is on screen already.
    func openAsRoot(_ target: URL) {
        let target = target.normalizedFileURL
        if target == url { selection = [] } else { navigate(to: target) }
        guard columnRoot != target else { return }
        columnRoot = target
        pruneColumnWatchers()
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
        readShowsHidden()
        if url.isRemote {
            let shown = Set(columnFolders + [previewFolder].compactMap { $0 })
            for folder in remoteListings.keys where !shown.contains(folder) { remoteListings[folder] = nil }
            for folder in remoteListings.keys where folder != url { fetch(folder) }
        }
        load()
    }

    /// Re-applies sort order and the folders-on-top preference without touching the disk.
    func applySort() {
        listingCache.removeAll()
        let arranged = arrange(unsortedItems, in: url)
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

    private func arrange(_ unsorted: [FileItem], in folder: URL) -> [FileItem] {
        let order = folder == url ? currentSort : FolderSortStore.order(for: folder) ?? settings.defaultSortCriteria
        let sorted = unsorted.sorted(using: SortCriterion.comparators(for: order))
        return settings.foldersOnTop
            ? sorted.filter(\.isBrowsable) + sorted.filter { !$0.isBrowsable }
            : sorted
    }

    private func showsHidden(in folder: URL) -> Bool {
        folder == url ? currentShowsHidden : HiddenFilesStore.choice(for: folder) ?? settings.showHidden
    }

    private func readFolder(_ folder: URL) throws -> [FileItem] {
        try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: FileItem.resourceKeys,
            options: showsHidden(in: folder) ? [] : [.skipsHiddenFiles]
        ).compactMap(FileItem.init(url:))
    }

    private func show(_ target: URL) {
        url = target
        selection = []
        quickLookURL = nil
        filterText = ""
        SidebarStore.shared.recordVisit(target)
        if !target.isInside(columnRoot) {
            columnRoot = target
        }
        load()
    }

    /// Shows what is known about the folder right away and brings it up to date in the background.
    private func loadRemote() {
        watcher = nil
        columnWatchers = [:]
        errorMessage = nil
        availableCapacity = nil
        unsortedItems = remoteListings[url] ?? []
        applySort()
        fetch(url)
    }

    private func fetch(_ folder: URL) {
        let request = UUID()
        requests[folder] = request
        loadingFolders.insert(folder)
        let showHidden = showsHidden(in: folder)
        Task { @MainActor [weak self] in
            let result: Result<[FileItem], Error>
            do {
                result = .success(try await RemoteSessions.shared.items(in: folder, showHidden: showHidden))
            } catch {
                result = .failure(error)
            }
            self?.finish(request, for: folder, with: result)
        }
    }

    private func finish(_ request: UUID, for folder: URL, with result: Result<[FileItem], Error>) {
        guard requests[folder] == request else { return }
        requests[folder] = nil
        loadingFolders.remove(folder)
        remoteListings[folder] = (try? result.get()) ?? []
        guard folder == url else {
            columnListingVersion += 1
            return
        }
        unsortedItems = remoteListings[folder] ?? []
        if case .failure(let error) = result { errorMessage = error.localizedDescription }
        applySort()
        selection.formIntersection(items.map(\.id))
    }

    private func load() {
        readSort()
        readShowsHidden()
        if url.isRemote { return loadRemote() }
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
