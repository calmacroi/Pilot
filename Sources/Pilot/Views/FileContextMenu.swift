import SwiftUI

/// Right-click menu for items in `folder`, shared by list and column view.
struct FileContextMenu: View {
    let ids: Set<URL>
    let folder: URL
    let pane: PaneModel
    let tab: TabModel
    let browser: BrowserModel

    var body: some View {
        if ids.isEmpty {
            Button("New Folder") { focusFolder(); browser.createFolder(in: pane) }
            Button("Paste") { focusFolder(); browser.paste(into: pane) }
                .disabled(!FileClipboard.shared.hasFiles)
            Divider()
            Button("Open in New Tab") { browser.newTab(at: folder) }
            Button("Open in Terminal") { browser.openInTerminal(folder) }
            Button("Run Command Here…") { browser.sheet = .runCommand(folder) }
            Button("Copy POSIX Path") { browser.copyPaths([folder]) }
            Button("Add to Sidebar") { browser.addToSidebar([folder]) }
            Divider()
            Button("Select Matching…") { focusFolder(); browser.sheet = .selectMatching(pane) }
            Button("Show in Finder") { NSWorkspace.shared.open(folder) }
        } else {
            let urls = ids.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            let folders = urls.compactMap(FileItem.init(url:)).filter(\.isBrowsable)

            Button("Open") { browser.open(ids, in: pane) }
            if !folders.isEmpty {
                Button("Open in New Tab") { folders.forEach { browser.newTab(at: $0.url) } }
            }
            Button("Quick Look") { selectInPane(); pane.quickLookURL = urls.first }
            Divider()
            Button(ids.count == 1 ? "Rename…" : "Rename \(ids.count) Items…") {
                selectInPane()
                browser.beginBatchRename(in: pane)
            }
            Button("Duplicate") { browser.duplicate(urls) }
            Button("Move to Trash") { browser.trash(urls) }
            Divider()
            Button("Cut") { browser.copyToClipboard(urls, cut: true) }
            Button("Copy") { browser.copyToClipboard(urls) }
            Button(urls.count == 1 ? "Copy POSIX Path" : "Copy POSIX Paths") { browser.copyPaths(urls) }
            if let other = tab.pane(oppositeTo: pane) {
                Divider()
                Button("Copy to “\(other.title)”") { browser.copy(urls, to: other.url) }
                Button("Move to “\(other.title)”") { browser.move(urls, to: other.url) }
            }
            Divider()
            Button("Add to Drop Stack") { browser.addToDropStack(urls) }
            if !folders.isEmpty {
                Button("Add to Sidebar") { browser.addToSidebar(urls) }
                Button("Open in Terminal") { folders.forEach { browser.openInTerminal($0.url) } }
            }
            Button("Run Command Here…") { browser.sheet = .runCommand(folders.count == 1 ? folders[0].url : folder) }
            Divider()
            Button("Show in Finder") { browser.revealInFinder(urls) }
        }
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
