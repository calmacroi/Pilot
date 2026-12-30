import AppKit
import SwiftUI

struct PilotCommands: Commands {
    let settings: AppSettings
    @FocusedValue(\.browser) private var browser
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "browser") }
                .keyboardShortcut("n")
            Button("New Tab") { browser?.newTab() }
                .keyboardShortcut("t")
                .disabled(browser == nil)
            Button("New Folder") { withPane { browser, pane in browser.createFolder(in: pane) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(browser == nil)
            Divider()
            Button("Quick Open…") { browser?.sheet = .quickOpen }
                .keyboardShortcut("p")
                .disabled(browser == nil)
            Button("Connect to Server…") { browser?.sheet = .connect(nil) }
                .keyboardShortcut("k")
                .disabled(browser == nil)
            Button("Find in Subfolders…") { withPane { browser, pane in browser.sheet = .search(browser.targetFolder(for: pane)) } }
                .keyboardShortcut("f")
            Divider()
            Button("Open") { withPane { browser, pane in browser.open(pane.selection, in: pane) } }
                .keyboardShortcut(.downArrow)
            Button("Quick Look") { withPane { browser, pane in browser.toggleQuickLook(in: pane) } }
                .keyboardShortcut("y")
            Button("Rename…") { withPane { browser, pane in browser.beginBatchRename(in: pane) } }
            Button("Duplicate") { withPane { browser, pane in browser.duplicate(pane.selectedURLs) } }
                .keyboardShortcut("d")
            Button("Move to Trash") {
                if isEditingText {
                    sendToTextField(#selector(NSResponder.deleteToBeginningOfLine(_:)))
                } else {
                    withPane { browser, pane in browser.trash(pane.selectedURLs) }
                }
            }
            .keyboardShortcut(.delete)
            Button("Show in Finder") { withPane { browser, pane in browser.revealInFinder(pane.selectedURLs) } }
                .keyboardShortcut("r")
            Button("Add to Sidebar") { withPane { browser, pane in browser.addToSidebar(pane.selectedURLs.isEmpty ? [pane.url] : pane.selectedURLs) } }
                .keyboardShortcut("t", modifiers: [.command, .control])
            Button("Add to Drop Stack") { withPane { browser, pane in browser.addToDropStack(pane.selectedURLs) } }
                .keyboardShortcut("d", modifiers: [.command, .control])
            Divider()
            Menu("Color") {
                Button("None") { setLabel(nil) }
                    .keyboardShortcut("0", modifiers: .control)
                ForEach(Array(FileLabel.standard.enumerated()), id: \.element) { index, label in
                    Button { setLabel(label) } label: {
                        Label { Text(label.title) } icon: { Image(nsImage: label.swatch) }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .control)
                }
                Divider()
                ForEach(settings.customLabels) { label in
                    Button { setLabel(label) } label: {
                        Label { Text(label.title) } icon: { Image(nsImage: label.swatch) }
                    }
                }
                Button("Other Color…") { withPane { browser, pane in browser.chooseColor(for: pane.selectedURLs) } }
            }
            .disabled(browser == nil)
            Menu("Compress") {
                ForEach(ArchiveTool.Format.allCases) { format in
                    Button("as \(format.title)") { withLocalSelection { $0.compress($1, format: format) } }
                }
            }
            Button("Extract") { withLocalSelection { $0.extract($1.filter(ArchiveTool.isArchive)) } }
            Divider()
            Button("Open in Terminal") { withPane { browser, pane in browser.openInTerminal(browser.targetFolder(for: pane)) } }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Run Command…") {
                withPane { browser, pane in
                    let folder = browser.targetFolder(for: pane)
                    if folder.isFileURL { browser.sheet = .runCommand(folder) } else { browser.openInTerminal(folder) }
                }
            }
                .keyboardShortcut("r", modifiers: [.command, .control])
            Divider()
            Button("Close Tab") {
                if let browser, browser.closeTab(browser.selectedTabID) { return }
                NSApp.keyWindow?.performClose(nil)
            }
            .keyboardShortcut("w")
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .pasteboard) {
            Button("Cut") {
                textFieldOr(#selector(NSText.cut(_:))) { browser, pane in browser.copyToClipboard(pane.selectedURLs, cut: true) }
            }
            .keyboardShortcut("x")
            Button("Copy") {
                textFieldOr(#selector(NSText.copy(_:))) { browser, pane in browser.copyToClipboard(pane.selectedURLs) }
            }
            .keyboardShortcut("c")
            Button("Paste") {
                textFieldOr(#selector(NSText.paste(_:))) { browser, pane in browser.paste(into: pane) }
            }
            .keyboardShortcut("v")
            Button("Move Item Here") {
                withPane { browser, pane in browser.paste(into: pane, forceMove: true) }
            }
            .keyboardShortcut("v", modifiers: [.command, .option])
            Button("Copy POSIX Path") { withPane { browser, pane in browser.copyPaths(pane.selectedURLs) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Divider()
            Button("Select All") {
                textFieldOr(#selector(NSText.selectAll(_:))) { _, pane in pane.selection = Set(pane.items.map(\.id)) }
            }
            .keyboardShortcut("a")
            Button("Select Matching…") { withPane { browser, pane in browser.sheet = .selectMatching(pane) } }
                .keyboardShortcut("a", modifiers: [.command, .control])
        }

        CommandGroup(after: .toolbar) {
            viewModeToggle("as List", .list, key: "1")
            viewModeToggle("as Columns", .columns, key: "2")
            Divider()
            Toggle("Dual Pane", isOn: Binding(
                get: { browser?.selectedTab.isDualPane ?? false },
                set: { _ in browser?.selectedTab.toggleDualPane() }
            ))
            .keyboardShortcut("u")
            .disabled(browser == nil)
            Button("Switch to Other Pane") {
                guard let tab = browser?.selectedTab, tab.isDualPane else { return }
                tab.activeSide = tab.activeSide == .left ? .right : .left
            }
            .keyboardShortcut("u", modifiers: [.command, .option])
            Button("Copy to Other Pane") { withPane { browser, pane in browser.transferSelection(from: pane, move: false) } }
                .keyboardShortcut(Self.functionKey(NSF5FunctionKey), modifiers: [])
            Button("Move to Other Pane") { withPane { browser, pane in browser.transferSelection(from: pane, move: true) } }
                .keyboardShortcut(Self.functionKey(NSF6FunctionKey), modifiers: [])
            Divider()
            Toggle("Show Hidden Files in This Folder", isOn: Binding(
                get: { browser?.activePane.showsHidden ?? false },
                set: { browser?.activePane.showsHidden = $0 }
            ))
            .keyboardShortcut(".", modifiers: [.command, .shift])
            .disabled(browser == nil)
            Button("Use Default for Hidden Files") { browser?.activePane.useDefaultShowsHidden() }
                .disabled(browser?.activePane.hasOwnShowsHidden != true)
            Menu("Sort By") {
                ForEach(SortKey.allCases) { key in
                    Toggle(key.title, isOn: Binding(
                        get: { browser?.activePane.sortCriteria.first?.key == key },
                        set: { _ in browser?.activePane.makePrimarySort(key) }
                    ))
                }
                Divider()
                Button("Reverse Order") { browser?.activePane.reversePrimarySort() }
                Divider()
                Button("Use Default Order for This Folder") { browser?.activePane.useDefaultSort() }
                    .disabled(browser?.activePane.hasOwnSort != true)
                Button("Make This the Default Order") { browser?.activePane.makeSortDefault() }
            }
            .disabled(browser == nil)
            Toggle("Folders Always on Top", isOn: Binding(get: { settings.foldersOnTop }, set: { settings.foldersOnTop = $0 }))
            Toggle("Calculate Folder Sizes", isOn: Binding(get: { settings.calculateFolderSizes }, set: { settings.calculateFolderSizes = $0 }))
            Button("Recalculate Folder Sizes") { browser?.recalculateFolderSizes() }
                .disabled(!settings.calculateFolderSizes)
            Divider()
            Toggle("Inspector", isOn: Binding(get: { settings.showInspector }, set: { settings.showInspector = $0 }))
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            Button("Compare Panes") { browser?.comparePanes() }
                .keyboardShortcut("k", modifiers: [.command, .control])
            Button("Sync Panes…") { browser?.prepareSync() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Toggle("Sync Browsing", isOn: Binding(
                get: { browser?.selectedTab.syncsBrowsing ?? false },
                set: { browser?.selectedTab.syncsBrowsing = $0 }
            ))
            .disabled(browser == nil)
            Divider()
            Button("Refresh") { browser?.activePane.reload() }
                .keyboardShortcut("r", modifiers: [.command, .option])
            Divider()
        }

        CommandMenu("Go") {
            Button("Back") { browser?.activePane.goBack() }
                .keyboardShortcut("[")
            Button("Forward") { browser?.activePane.goForward() }
                .keyboardShortcut("]")
            Button("Enclosing Folder") { browser?.activePane.goUp() }
                .keyboardShortcut(.upArrow)
            Divider()
            goButton("Applications", "/Applications", "a")
            goButton("Desktop", "~/Desktop", "d")
            goButton("Documents", "~/Documents", "o")
            goButton("Downloads", "~/Downloads", "l", modifiers: [.command, .option])
            goButton("Home", "~", "h")
            Divider()
            Menu("Recent Folders") {
                ForEach(SidebarStore.shared.recents, id: \.self) { url in
                    Button(url.displayName) { browser?.activePane.navigate(to: url) }
                }
                Divider()
                Button("Clear Menu") { SidebarStore.shared.clearRecents() }
            }
            Divider()
            Button("Go to Folder…") { browser?.sheet = .goToFolder }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .help) {
            Button("Pilot Help") { openHelp(nil) }
                .keyboardShortcut("?")
            Button("Keyboard Shortcuts") { openHelp("shortcuts") }
            Button("Connecting to a Server") { openHelp("sftp") }
        }

        CommandGroup(before: .windowList) {
            Button("Show Previous Tab") { browser?.selectTab(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Button("Show Next Tab") { browser?.selectTab(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Next Tab") { browser?.selectTab(offset: 1) }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Tab") { browser?.selectTab(offset: -1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            ForEach(1..<10) { number in
                Button("Show Tab \(number)") {
                    if number == 9 {
                        browser?.selectTab(at: (browser?.tabs.count ?? 1) - 1)
                    } else {
                        browser?.selectTab(at: number - 1)
                    }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(number)")))
            }
            Divider()
        }
    }

    private func openHelp(_ topicID: String?) {
        if let topicID { HelpNavigator.shared.topicID = topicID }
        openWindow(id: HelpView.windowID)
    }

    private func goButton(_ title: String, _ path: String, _ key: KeyEquivalent, modifiers: EventModifiers = [.command, .shift]) -> some View {
        Button(title) {
            browser?.activePane.navigate(to: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        }
        .keyboardShortcut(key, modifiers: modifiers)
    }

    private func viewModeToggle(_ title: String, _ mode: ViewMode, key: KeyEquivalent) -> some View {
        Toggle(title, isOn: Binding(
            get: { browser?.activePane.viewMode == mode },
            set: { _ in browser?.activePane.viewMode = mode }
        ))
        .keyboardShortcut(key, modifiers: [.command, .option])
        .disabled(browser == nil)
    }

    private func withPane(_ action: (BrowserModel, PaneModel) -> Void) {
        guard let browser else { return }
        action(browser, browser.activePane)
    }

    private func setLabel(_ label: FileLabel?) {
        withPane { browser, pane in browser.setLabel(label, on: pane.selectedURLs) }
    }

    /// Archives can only be made from and unpacked to files on disk.
    private func withLocalSelection(_ action: (BrowserModel, [URL]) -> Void) {
        withPane { browser, pane in
            let urls = pane.selectedURLs.filter(\.isFileURL)
            if !urls.isEmpty { action(browser, urls) }
        }
    }

    /// Text fields (rename, go to folder) keep their standard editing shortcuts.
    private func textFieldOr(_ selector: Selector, _ action: (BrowserModel, PaneModel) -> Void) {
        if isEditingText {
            sendToTextField(selector)
        } else {
            withPane(action)
        }
    }

    private var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSText
    }

    private func sendToTextField(_ selector: Selector) {
        NSApp.sendAction(selector, to: nil, from: nil)
    }

    private static func functionKey(_ code: Int) -> KeyEquivalent {
        KeyEquivalent(Character(UnicodeScalar(UInt16(code))!))
    }
}
