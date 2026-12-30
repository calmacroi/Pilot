import AppKit

/// Builds the right-click menu for items in `folder`, shared by list and column view.
@MainActor
struct FileMenu {
    let ids: Set<URL>
    let folder: URL
    let pane: PaneModel
    let tab: TabModel
    let browser: BrowserModel

    func make() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let groups = ids.isEmpty ? folderItems : fileItems
        for (index, group) in groups.filter({ !$0.isEmpty }).enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            group.forEach(menu.addItem)
        }
        return menu
    }

    private func item(_ title: String, isEnabled: Bool = true, _ action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = ActionMenuItem(title) { MainActor.assumeIsolated(action) }
        item.isEnabled = isEnabled
        return item
    }

    private var folderItems: [[NSMenuItem]] {
        let isLocal = !folder.isRemote
        return [
            [
                item("New Folder") { focusFolder(); browser.createFolder(in: pane) },
                item("Paste", isEnabled: FileClipboard.shared.hasFiles) { focusFolder(); browser.paste(into: pane) },
            ],
            [
                item("Open in New Tab") { browser.newTab(at: folder) },
                item("Open in Terminal") { browser.openInTerminal(folder) },
                isLocal ? item("Run Command Here…") { browser.sheet = .runCommand(folder) } : nil,
                item("Copy POSIX Path") { browser.copyPaths([folder]) },
                isLocal ? item("Add to Sidebar") { browser.addToSidebar([folder]) } : nil,
            ].compactMap { $0 },
            [
                hiddenFilesItem("Show Hidden Files", for: folder),
                item("Refresh") { pane.reload() },
                item("Find in Subfolders…") { browser.sheet = .search(folder) },
                item("Select Matching…") { focusFolder(); browser.sheet = .selectMatching(pane) },
            ],
            isLocal ? [item("Show in Finder") { NSWorkspace.shared.open(folder) }] : [],
        ]
    }

    private var fileItems: [[NSMenuItem]] {
        let urls = ids.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let files = urls.compactMap(FileItem.init(url:))
        let folders = files.filter(\.isBrowsable)
        let isLocal = !folder.isRemote
        var groups: [[NSMenuItem]] = [
            [
                item("Open") { browser.open(ids, in: pane) },
                folders.isEmpty ? nil : item("Open in New Tab") { folders.forEach { browser.newTab(at: $0.url) } },
                item("Quick Look", isEnabled: isLocal || files.contains { !$0.isDirectory }) { selectInPane(); browser.toggleQuickLook(in: pane) },
            ].compactMap { $0 },
            [
                item(ids.count == 1 ? "Rename…" : "Rename \(ids.count) Items…", isEnabled: isLocal || ids.count == 1) {
                    selectInPane()
                    browser.beginBatchRename(in: pane)
                },
                item("Duplicate") { browser.duplicate(urls) },
                item(isLocal ? "Move to Trash" : "Delete from Server…") { browser.trash(urls) },
            ],
            [
                item("Cut") { browser.copyToClipboard(urls, cut: true) },
                item("Copy") { browser.copyToClipboard(urls) },
                item(urls.count == 1 ? "Copy POSIX Path" : "Copy POSIX Paths") { browser.copyPaths(urls) },
            ],
        ]
        if let other = tab.pane(oppositeTo: pane) {
            groups.append([
                item("Copy to “\(other.title)”") { browser.copy(urls, to: other.url) },
                item("Move to “\(other.title)”") { browser.move(urls, to: other.url) },
            ])
        }
        guard isLocal else { return groups }
        groups.append(
            ArchiveTool.Format.allCases.map { format in
                item("Compress as \(format.title)") { browser.compress(urls, format: format) }
            } + (urls.contains(where: ArchiveTool.isArchive) ? [item("Extract Here") { browser.extract(urls.filter(ArchiveTool.isArchive)) }] : [])
        )
        let plainFiles = files.filter { !$0.isDirectory }
        groups.append([
            colorMenu(for: urls, files: files),
            item("Add to Drop Stack") { browser.addToDropStack(urls) },
            folders.isEmpty ? nil : item("Add to Sidebar") { browser.addToSidebar(urls) },
            folders.isEmpty ? nil : item("Add to Locations") { browser.addToLocations(urls) },
            folders.count == 1 && files.count == 1 ? hiddenFilesItem("Show Hidden Files Inside", for: folders[0].url) : nil,
            folders.isEmpty ? nil : item("Open in Terminal") { folders.forEach { browser.openInTerminal($0.url) } },
            item("Run Command Here…") { browser.sheet = .runCommand(folders.count == 1 ? folders[0].url : folder) },
            plainFiles.count == 2 && files.count == 2 ? item("Compare Files") { browser.compareFiles(plainFiles[0].url, plainFiles[1].url) } : nil,
        ].compactMap { $0 })
        groups.append([item("Show in Finder") { browser.revealInFinder(urls) }])
        return groups
    }

    private func hiddenFilesItem(_ title: String, for folder: URL) -> NSMenuItem {
        let shows = HiddenFilesStore.shows(in: folder)
        let entry = item(title) { HiddenFilesStore.set(!shows, for: folder) }
        entry.state = shows ? .on : .off
        return entry
    }

    private func colorMenu(for urls: [URL], files: [FileItem]) -> NSMenuItem {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(item("None") { browser.setLabel(nil, on: urls) })
        for label in AppSettings.shared.labels(including: files.compactMap(\.label)) {
            if label == AppSettings.shared.customLabels.first { menu.addItem(.separator()) }
            let entry = item(label.title) { browser.setLabel(label, on: urls) }
            entry.image = label.swatch
            let count = files.filter { $0.label == label }.count
            entry.state = count == 0 ? .off : count == files.count ? .on : .mixed
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(item("Other Color…") { browser.chooseColor(for: urls) })
        let parent = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        parent.submenu = menu
        return parent
    }

    /// Column view can show menus for a parent column; actions on "the pane" must target that folder.
    private func focusFolder() {
        pane.navigate(to: folder, recordHistory: false)
    }

    private func selectInPane() {
        focusFolder()
        pane.selection = ids
    }
}
