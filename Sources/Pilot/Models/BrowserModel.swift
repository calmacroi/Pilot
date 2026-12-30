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

    enum Sheet: Identifiable {
        case goToFolder
        case batchRename(urls: [URL], pane: PaneModel)
        case selectMatching(PaneModel)
        case runCommand(URL)
        case connect(RemoteConnection?)
        case sync(left: URL, right: URL)
        case search(URL)
        case quickOpen
        case leftovers(app: String, [AppLeftover])

        var id: String {
            switch self {
            case .goToFolder: "goToFolder"
            case .batchRename: "batchRename"
            case .selectMatching: "selectMatching"
            case .runCommand: "runCommand"
            case .connect: "connect"
            case .sync: "sync"
            case .search: "search"
            case .quickOpen: "quickOpen"
            case .leftovers: "leftovers"
            }
        }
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
        NotificationCenter.default.addObserver(forName: .pilotFilesChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadAllPanes() }
        }
        NotificationCenter.default.addObserver(forName: .pilotSortingChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tabs.flatMap { [$0.left, $0.right].compactMap { $0 } }.forEach { $0.refreshSort() }
            }
        }
        NotificationCenter.default.addObserver(forName: .pilotHiddenFilesChanged, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let folder = note.object as? URL else { return }
                self.tabs.flatMap { [$0.left, $0.right].compactMap { $0 } }.filter { $0.isShowing(folder) }.forEach { $0.reload() }
            }
        }
        // Watching a folder doesn't reveal new colors of its items, e.g. ones set in Finder.
        for name in [Notification.Name.pilotLabelsChanged, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadLocalPanes() }
            }
        }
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
        for file in targets where !file.isBrowsable {
            if file.url.isRemote { edit(file.url) } else { NSWorkspace.shared.open(file.url) }
        }
    }

    /// Opens a server file in its default app; saving there uploads it again.
    private func edit(_ url: URL) {
        TransferQueue.shared.add("Open “\(url.lastPathComponent)”", symbol: "arrow.down.circle", completion: report) { counters in
            try await RemoteEditor.shared.edit(url, progress: counters)
            return true
        }
    }

    /// Reacts to a key pressed in a file list. Returns false for keys the list should handle itself.
    func handle(_ key: FileListView.Key, in pane: PaneModel) -> Bool {
        switch key {
        case .space:
            toggleQuickLook(in: pane)
        case .enter:
            guard !pane.selection.isEmpty else { return false }
            beginBatchRename(in: pane)
        case .tab:
            guard selectedTab.isDualPane else { return false }
            selectedTab.activeSide = selectedTab.activeSide == .left ? .right : .left
        case .left, .right:
            return false
        }
        return true
    }

    /// Shows a typed POSIX path (`~` allowed) or `sftp://` address in the pane; a file path shows its
    /// folder with the file selected. Returns an error message when the path doesn't exist.
    func goTo(path: String, in pane: PaneModel) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("sftp:") {
            guard let url = URL(typedAddress: trimmed) else { return "“\(trimmed)” isn't a server address." }
            pane.navigate(to: url)
            return nil
        }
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
        guard pane.quickLookURL == nil else { return pane.quickLookURL = nil }
        guard let item = pane.selectedItems.first else { return }
        guard item.url.isRemote else { return pane.quickLookURL = item.url }
        guard !item.isDirectory else { return }
        TransferQueue.shared.add("Preview “\(item.name)”", symbol: "eye", completion: report) { [weak pane] counters in
            let copy = try await RemoteEditor.shared.download(item.url, progress: counters)
            if pane?.selection == [item.id] { pane?.quickLookURL = copy }
            return true
        }
    }

    func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls.filter(\.isFileURL))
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
        TransferQueue.shared.transfer(urls, into: folder, move: false, completion: report)
    }

    func move(_ urls: [URL], to folder: URL) {
        TransferQueue.shared.transfer(urls, into: folder, move: true, completion: report)
    }

    func duplicate(_ urls: [URL]) {
        for (folder, items) in Dictionary(grouping: urls, by: { $0.deletingLastPathComponent().normalizedFileURL }) {
            copy(items, to: folder)
        }
    }

    /// Moves items to the Trash. Server files are deleted for good after asking.
    func trash(_ urls: [URL]) {
        guard let first = urls.first else { return }
        let what = urls.count == 1 ? "“\(first.lastPathComponent)”" : "\(urls.count) items"
        if first.isRemote {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Delete \(what) from “\(first.host(percentEncoded: false) ?? "the server")”?"
            alert.informativeText = "Servers have no Trash, so this can't be undone. Folders are deleted with everything in them."
            alert.addButton(withTitle: "Cancel")
            let delete = alert.addButton(withTitle: "Delete")
            delete.hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        let apps = AppSettings.shared.findsAppLeftovers ? urls.filter { $0.isFileURL && $0.pathExtension == "app" } : []
        let leftovers = apps.count == 1 ? AppUninstaller.leftovers(of: apps[0]) : []
        TransferQueue.shared.add("\(first.isRemote ? "Delete" : "Trash") \(what)", symbol: "trash") { [weak self] state in
            self?.report(state)
            if state == .finished, !leftovers.isEmpty {
                self?.sheet = .leftovers(app: apps[0].deletingPathExtension().lastPathComponent, leftovers)
            }
        } work: { counters in
            counters.update { $0.totalFiles = urls.count }
            for url in urls {
                counters.update { $0.current = url.lastPathComponent }
                try await FileAccess.remove(url)
                counters.update { $0.files += 1 }
            }
            return true
        }
    }

    func compress(_ urls: [URL], format: ArchiveTool.Format) {
        guard let first = urls.first else { return }
        let what = urls.count == 1 ? "“\(first.lastPathComponent)”" : "\(urls.count) items"
        TransferQueue.shared.add("Compress \(what)", symbol: "archivebox", completion: report) { _ in
            _ = try await ArchiveTool.compress(urls, format: format)
            return true
        }
    }

    func extract(_ archives: [URL]) {
        for archive in archives {
            TransferQueue.shared.add("Extract “\(archive.lastPathComponent)”", symbol: "archivebox", completion: report) { _ in
                _ = try await ArchiveTool.extract(archive)
                return true
            }
        }
    }

    /// Shows the differences between two files in FileMerge.
    func compareFiles(_ first: URL, _ second: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/opendiff")
        process.arguments = [first.path, second.path]
        process.terminationHandler = { [weak self] finished in
            guard finished.terminationStatus != 0 else { return }
            Task { @MainActor in self?.errorMessage = "Comparing files needs FileMerge, which comes with Xcode." }
        }
        do { try process.run() } catch { errorMessage = error.localizedDescription }
    }

    /// Shows an error if a task failed.
    private func report(_ state: TransferJob.State) {
        if case .failed(let message) = state { errorMessage = message }
    }

    // MARK: Servers

    /// Connects to a server and shows its start folder in the active pane.
    func connect(_ connection: RemoteConnection) async throws {
        let pane = activePane
        let client = try await RemoteSessions.shared.connect(connection)
        let start = connection.initialPath.trimmingCharacters(in: .whitespaces)
        let relative = start.hasPrefix("~/") ? String(start.dropFirst(2)) : start == "~" ? "" : start
        pane.openAsRoot(connection.url(path: try await client.realPath(relative.isEmpty ? "." : relative)))
    }

    /// Closes a server connection; panes showing the server return to the home folder.
    func disconnect(_ connection: RemoteConnection) {
        for pane in tabs.flatMap({ [$0.left, $0.right].compactMap { $0 } }) where pane.url.isRemote && pane.url.remoteKey == connection.key {
            pane.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
        }
        RemoteSessions.shared.disconnect(connection.key)
    }

    /// Like `connect`, but reports problems in an alert.
    func openConnection(_ connection: RemoteConnection) {
        Task {
            do {
                try await connect(connection)
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Copies or moves the pane's selection to the opposite pane in dual-pane mode.
    func transferSelection(from pane: PaneModel, move shouldMove: Bool) {
        guard let tab = tabs.first(where: { $0.contains(pane) }),
              let target = tab.pane(oppositeTo: pane) else { return }
        let urls = pane.selectedURLs
        guard !urls.isEmpty else { return }
        shouldMove ? move(urls, to: target.url) : copy(urls, to: target.url)
    }

    /// Handles items dropped onto a folder: moves within a disk or server, copies otherwise, like
    /// Finder. `copy` forces copying.
    @discardableResult
    func drop(_ urls: [URL], into folder: URL, copy forcesCopy: Bool = false) -> Bool {
        let folder = folder.normalizedFileURL
        let sources = urls.map { $0.resolvedFileURL.normalizedFileURL }.filter { $0.isFileURL || $0.isRemote }
        if forcesCopy || !DragPasteboard.movesByDefault(sources, to: folder) {
            guard !sources.isEmpty else { return false }
            copy(sources, to: folder)
            return true
        }
        let incoming = sources.filter { $0.deletingLastPathComponent().normalizedFileURL != folder }
        guard !incoming.isEmpty else { return false }
        move(incoming, to: folder)
        return true
    }

    func createFolder(in pane: PaneModel) {
        let folder = pane.url
        Task {
            do {
                let url = try await FileAccess.freeURL(for: "untitled folder", in: folder)
                try await FileAccess.makeDirectory(url)
                guard pane.url == folder else { return }
                pane.reload()
                let created = url.normalizedFileURL
                pane.selection = [created]
                rename = RenameRequest(url: created, pane: pane, newName: created.lastPathComponent)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Renames the selection: a name prompt for one item, the batch rename sheet for several.
    func beginBatchRename(in pane: PaneModel) {
        let urls = pane.selectedURLs
        if urls.count == 1 {
            beginRename(in: pane)
        } else if urls.contains(where: \.isRemote) {
            infoMessage = ("Rename One at a Time", "Several items can't be renamed at once on a server.")
        } else if !urls.isEmpty {
            sheet = .batchRename(urls: urls, pane: pane)
        }
    }

    // MARK: Tools

    func openInTerminal(_ folder: URL) {
        if let login = RemoteConnection(url: folder) {
            // The ssh:// handler opens a session in the user's terminal.
            var components = URLComponents()
            components.scheme = "ssh"
            components.host = login.host
            components.user = login.user.isEmpty ? nil : login.user
            components.port = login.port
            if let url = components.url { NSWorkspace.shared.open(url) }
            return
        }
        TerminalLauncher.open(folder, bundleID: AppSettings.shared.terminalBundleID)
    }

    /// Folder an action applies to: the single selected folder, else the folder the pane shows.
    func targetFolder(for pane: PaneModel) -> URL {
        pane.previewFolder ?? pane.url
    }

    func addToSidebar(_ urls: [URL]) {
        urls.compactMap(FileItem.init(url:)).filter(\.isBrowsable).forEach { SidebarStore.shared.addFavorite($0.url) }
    }

    func addToLocations(_ urls: [URL]) {
        urls.compactMap(FileItem.init(url:)).filter(\.isBrowsable).forEach { LocationStore.shared.add($0.url) }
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

    /// Opens the sync window for the folders in the two panes.
    func prepareSync() {
        let tab = selectedTab
        guard tab.isDualPane, let right = tab.right else {
            infoMessage = ("Sync Folders", "Turn on dual pane (⌘U) to sync two folders.")
            return
        }
        sheet = .sync(left: tab.left.url, right: right.url)
    }

    func recalculateFolderSizes() {
        FolderSizeService.shared.invalidateAll()
        reloadAllPanes()
    }

    /// Re-reads every pane, so the result of a copy or move shows at once in any folder.
    func reloadAllPanes() {
        for pane in tabs.flatMap({ [$0.left, $0.right].compactMap { $0 } }) {
            // An unreachable server would ask for the password again; the user can refresh by hand.
            if pane.url.isRemote, pane.errorMessage != nil { continue }
            pane.reload()
        }
    }

    private func reloadLocalPanes() {
        for pane in tabs.flatMap({ [$0.left, $0.right].compactMap { $0 } }) where !pane.url.isRemote { pane.reload() }
    }

    /// Asks for a color, gives it to the items and adds it to the colors on offer.
    func chooseColor(for urls: [URL]) {
        let urls = urls.filter(\.isFileURL)
        guard let first = urls.first else { return }
        let title = urls.count == 1 ? "Color for “\(first.lastPathComponent)”" : "Color for \(urls.count) Items"
        ColorPanel.shared.pick(title: title, initial: FileLabelStore.label(of: first)?.color) { [weak self] color in
            guard let label = FileLabel(color: color) else { return }
            let settings = AppSettings.shared
            if !settings.customLabels.contains(label) { settings.customLabels.append(label) }
            self?.setLabel(label, on: urls, toggles: false)
        }
    }

    /// Colors the items; if `toggles` is set and they all have the color already, removes it.
    /// Items on servers are left out.
    func setLabel(_ label: FileLabel?, on urls: [URL], toggles: Bool = true) {
        let urls = urls.filter(\.isFileURL)
        guard !urls.isEmpty else { return }
        let removes = label == nil || toggles && urls.allSatisfy { FileLabelStore.label(of: $0) == label }
        var failures: [String] = []
        for url in urls {
            do { try FileLabelStore.set(removes ? nil : label, on: url) } catch { failures.append(error.localizedDescription) }
        }
        NotificationCenter.default.post(name: .pilotLabelsChanged, object: nil)
        if let first = failures.first {
            errorMessage = failures.count == 1 ? first : "\(first)\n\(failures.count - 1) more couldn't be changed either."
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
        Task {
            do {
                let newURL = try await FileAccess.rename(request.url, to: request.newName)
                request.pane.reload()
                request.pane.selection = [newURL]
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
