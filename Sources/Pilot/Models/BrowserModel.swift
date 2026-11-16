import AppKit
import Observation

/// State of one browser window: its tabs and the file actions its UI triggers.
@MainActor
@Observable
final class BrowserModel {
    private(set) var tabs: [TabModel]
    var selectedTabID: TabModel.ID
    /// Error to show in an alert.
    var errorMessage: String?
    /// Pending rename prompt.
    var rename: RenameRequest?
    /// Sheet currently shown over the window.
    var sheet: Sheet?
    /// Informational alert, e.g. a folder comparison summary.
    var infoMessage: (title: String, message: String)?
    /// Sync waiting for the user's confirmation.
    var pendingSync: SyncRequest?

    enum Sheet: Identifiable {
        case goToFolder
        case batchRename(urls: [URL], pane: PaneModel)
        case selectMatching(PaneModel)
        case runCommand(URL)

        var id: String {
            switch self {
            case .goToFolder: "goToFolder"
            case .batchRename: "batchRename"
            case .selectMatching: "selectMatching"
            case .runCommand: "runCommand"
            }
        }
    }

    struct SyncRequest {
        let urls: [URL]
        let destination: URL
        let destinationTitle: String
    }

    struct RenameRequest {
        let url: URL
        let pane: PaneModel
        var newName: String
    }

    init(url: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let tab = TabModel(url: url)
        tabs = [tab]
        selectedTabID = tab.id
    }

    var selectedTab: TabModel {
        tabs.first { $0.id == selectedTabID } ?? tabs[0]
    }

    var activePane: PaneModel { selectedTab.activePane }

    // MARK: Tabs

    /// Opens a tab right of the current one, showing `url` or the current folder.
    func newTab(at url: URL? = nil) {
        let tab = TabModel(url: url ?? activePane.url)
        tabs.insert(tab, at: selectedIndex + 1)
        selectedTabID = tab.id
    }

    /// Closes a tab. Returns false when it is the last one, so the window should close instead.
    @discardableResult
    func closeTab(_ id: TabModel.ID) -> Bool {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }) else { return false }
        tabs.remove(at: index)
        if id == selectedTabID {
            selectedTabID = tabs[min(index, tabs.count - 1)].id
        }
        return true
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedTabID = tabs[index].id
    }

    /// Selects the tab `offset` positions away, wrapping around.
    func selectTab(offset: Int) {
        let count = tabs.count
        selectTab(at: ((selectedIndex + offset) % count + count) % count)
    }

    /// Reorders tabs by dropping `id` onto the position of `targetID`.
    func moveTab(_ id: TabModel.ID, to targetID: TabModel.ID) {
        guard id != targetID,
              let from = tabs.firstIndex(where: { $0.id == id }),
              let to = tabs.firstIndex(where: { $0.id == targetID }) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: to)
    }

    private var selectedIndex: Int {
        tabs.firstIndex { $0.id == selectedTabID } ?? 0
    }

    // MARK: Opening

    /// Opens items: a single folder navigates, several folders open in new tabs, files launch.
    func open(_ ids: Set<URL>, in pane: PaneModel) {
        let targets = ids.sorted { $0.path < $1.path }.compactMap(FileItem.init(url:))
        let folders = targets.filter(\.isBrowsable)
        if targets.count == 1, let folder = folders.first {
            pane.navigate(to: folder.url)
            return
        }
        folders.forEach { newTab(at: $0.url) }
        targets.filter { !$0.isBrowsable }.forEach { NSWorkspace.shared.open($0.url) }
    }

    /// Shows a typed POSIX path (`~` allowed) in the pane; a file path shows its folder with the
    /// file selected. Returns an error message when the path doesn't exist.
    func goTo(path: String, in pane: PaneModel) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (trimmed as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory) else {
            return "“\(trimmed)” doesn't exist."
        }
        let url = URL(fileURLWithPath: expanded).normalizedFileURL
        if isDirectory.boolValue {
            pane.navigate(to: url)
        } else {
            pane.navigate(to: url.deletingLastPathComponent())
            pane.selection = [url]
        }
        return nil
    }

    func toggleQuickLook(in pane: PaneModel) {
        pane.quickLookURL = pane.quickLookURL == nil ? pane.selectedURLs.first : nil
    }

    func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPaths(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    // MARK: Clipboard

    func copyToClipboard(_ urls: [URL], cut: Bool = false) {
        guard !urls.isEmpty else { return }
        FileClipboard.shared.write(urls, cut: cut)
    }

    /// Pastes into the pane's folder; moves when the items were cut or `forceMove` is set.
    func paste(into pane: PaneModel, forceMove: Bool = false) {
        let (urls, isCut) = FileClipboard.shared.read()
        guard !urls.isEmpty else { return }
        let folder = pasteDestination(for: urls, in: pane)
        if isCut || forceMove {
            FileClipboard.shared.clearCut()
            move(urls, to: folder)
        } else {
            copy(urls, to: folder)
        }
    }

    /// Where pasting `urls` goes: the selected folder, unless that folder is (inside) one of the
    /// pasted items, e.g. right after copying it; then the folder the pane shows, like Finder.
    func pasteDestination(for urls: [URL], in pane: PaneModel) -> URL {
        let target = targetFolder(for: pane)
        let pastesIntoItself = urls.contains { url in
            let source = url.resolvedFileURL.normalizedFileURL.path
            return target.path == source || target.path.hasPrefix(source.hasSuffix("/") ? source : source + "/")
        }
        return pastesIntoItself ? pane.url : target
    }

    // MARK: File operations

    func copy(_ urls: [URL], to folder: URL) {
        runInBackground { try FileOperations.copy(urls, to: folder) }
    }

    func move(_ urls: [URL], to folder: URL) {
        runInBackground { try FileOperations.move(urls, to: folder) }
    }

    func duplicate(_ urls: [URL]) {
        runInBackground { try FileOperations.duplicate(urls) }
    }

    func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        runInBackground { try FileOperations.trash(urls) }
    }

    /// Copies or moves the pane's selection to the opposite pane in dual-pane mode.
    func transferSelection(from pane: PaneModel, move shouldMove: Bool) {
        guard let tab = tabs.first(where: { $0.contains(pane) }),
              let target = tab.pane(oppositeTo: pane) else { return }
        let urls = pane.selectedURLs
        guard !urls.isEmpty else { return }
        shouldMove ? move(urls, to: target.url) : copy(urls, to: target.url)
    }

    /// Handles items dropped onto a pane: moves within a volume, copies across volumes, like Finder.
    func drop(_ urls: [URL], into folder: URL) -> Bool {
        let incoming = urls.map(\.resolvedFileURL).filter { $0.deletingLastPathComponent().normalizedFileURL != folder }
        guard !incoming.isEmpty else { return false }
        let sameVolume = incoming.allSatisfy { volumeID(of: $0) == volumeID(of: folder) }
        sameVolume ? move(incoming, to: folder) : copy(incoming, to: folder)
        return true
    }

    func createFolder(in pane: PaneModel) {
        do {
            let url = try FileOperations.createFolder(in: pane.url)
            pane.reload()
            pane.selection = [url]
            rename = RenameRequest(url: url, pane: pane, newName: url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Renames the selection: a name prompt for one item, the batch rename sheet for several.
    func beginBatchRename(in pane: PaneModel) {
        let urls = pane.selectedURLs
        if urls.count == 1 {
            beginRename(in: pane)
        } else if !urls.isEmpty {
            sheet = .batchRename(urls: urls, pane: pane)
        }
    }

    // MARK: Path Finder tools

    func openInTerminal(_ folder: URL) {
        TerminalLauncher.open(folder, bundleID: AppSettings.shared.terminalBundleID)
    }

    /// Folder an action applies to: the single selected folder, else the folder the pane shows.
    func targetFolder(for pane: PaneModel) -> URL {
        pane.previewFolder ?? pane.url
    }

    func addToSidebar(_ urls: [URL]) {
        urls.compactMap(FileItem.init(url:)).filter(\.isBrowsable).forEach { SidebarStore.shared.addFavorite($0.url) }
    }

    func addToDropStack(_ urls: [URL]) {
        DropStack.shared.add(urls)
    }

    /// Where the Drop Stack empties into: the selected folder, else the active pane's folder.
    var dropStackDestination: URL {
        targetFolder(for: activePane)
    }

    /// Copies or moves everything on the Drop Stack into `dropStackDestination` and empties it.
    func emptyDropStack(move shouldMove: Bool) {
        let stack = DropStack.shared
        stack.pruneMissing()
        guard !stack.items.isEmpty else { return }
        let folder = dropStackDestination
        shouldMove ? move(stack.items, to: folder) : copy(stack.items, to: folder)
        stack.clear()
    }

    /// Selects the differences between the two panes and reports a summary.
    func comparePanes() {
        let tab = selectedTab
        guard tab.isDualPane, let right = tab.right else {
            infoMessage = ("Compare Folders", "Turn on dual pane (⌘U) to compare two folders.")
            return
        }
        let result = FolderComparer.compare(left: tab.left.items, right: right.items)
        tab.left.selection = Set(result.leftToRight)
        right.selection = Set(result.rightToLeft)
        infoMessage = ("“\(tab.left.title)” ↔ “\(right.title)”", result.summary)
    }

    /// Prepares copying everything missing or newer from the active pane to the other pane.
    func prepareSync() {
        let tab = selectedTab
        guard let other = tab.pane(oppositeTo: tab.activePane) else {
            infoMessage = ("Sync Folders", "Turn on dual pane (⌘U) to sync two folders.")
            return
        }
        let source = tab.activePane
        let result = FolderComparer.compare(left: source.items, right: other.items)
        guard !result.leftToRight.isEmpty else {
            infoMessage = ("Already in Sync", "“\(other.title)” already has everything from “\(source.title)”.")
            return
        }
        pendingSync = SyncRequest(urls: result.leftToRight, destination: other.url, destinationTitle: other.title)
    }

    func performSync() {
        guard let request = pendingSync else { return }
        pendingSync = nil
        runInBackground { try FileOperations.copyReplacing(request.urls, to: request.destination) }
    }

    func recalculateFolderSizes() {
        FolderSizeService.shared.invalidateAll()
        reloadAllPanes()
    }

    /// Re-reads every pane, so the result of a copy or move shows at once in any folder.
    func reloadAllPanes() {
        for tab in tabs {
            tab.left.reload()
            tab.right?.reload()
        }
    }

    /// Asks for a new name for the pane's single selected item.
    func beginRename(in pane: PaneModel) {
        guard pane.selection.count == 1, let url = pane.selection.first else { return }
        rename = RenameRequest(url: url, pane: pane, newName: url.lastPathComponent)
    }

    func commitRename() {
        guard let request = rename else { return }
        rename = nil
        do {
            let newURL = try FileOperations.rename(request.url, to: request.newName)
            request.pane.reload()
            request.pane.selection = [newURL]
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runInBackground(_ operation: @escaping @Sendable () throws -> Void) {
        Task { [weak self] in
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    try operation()
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if let failure { self?.errorMessage = failure }
            self?.reloadAllPanes()
        }
    }

    private func volumeID(of url: URL) -> NSObject? {
        (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }
}
