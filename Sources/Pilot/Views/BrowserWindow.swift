import SwiftUI

struct BrowserWindow: View {
    @State private var browser = BrowserModel()
    @Environment(AppSettings.self) private var settings

    var body: some View {
        NavigationSplitView {
            SidebarView(browser: browser)
                .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 300)
        } detail: {
            VStack(spacing: 0) {
                TabBar(browser: browser)
                Divider()
                TabContentView(tab: browser.selectedTab, browser: browser)
                    .id(browser.selectedTab.id)
            }
            .inspector(isPresented: Binding(get: { settings.showInspector }, set: { settings.showInspector = $0 })) {
                InspectorView(browser: browser)
                    .inspectorColumnWidth(min: 220, ideal: 270, max: 420)
            }
        }
        .navigationTitle(browser.selectedTab.title)
        .toolbar { BrowserToolbar(browser: browser, settings: settings) }
        .searchable(
            text: Binding(get: { browser.activePane.filterText }, set: { browser.activePane.filterText = $0 }),
            placement: .toolbar,
            prompt: "Filter"
        )
        .focusedSceneValue(\.browser, browser)
        .alert(
            browser.infoMessage?.title ?? "",
            isPresented: Binding(get: { browser.infoMessage != nil }, set: { if !$0 { browser.infoMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(browser.infoMessage?.message ?? "")
        }
        .alert(
            "The operation couldn't be completed",
            isPresented: Binding(
                get: { browser.errorMessage != nil },
                set: { if !$0 { browser.errorMessage = nil } }
            ),
            presenting: browser.errorMessage
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
        .alert(
            "Rename",
            isPresented: Binding(
                get: { browser.rename != nil },
                set: { if !$0 { browser.rename = nil } }
            )
        ) {
            TextField("Name", text: Binding(
                get: { browser.rename?.newName ?? "" },
                set: { browser.rename?.newName = $0 }
            ))
            Button("Rename") { browser.commitRename() }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { browser.rename = nil }
        }
        .sheet(item: $browser.sheet) { sheet in
            switch sheet {
            case .goToFolder:
                GoToFolderSheet(browser: browser)
            case .batchRename(let urls, let pane):
                BatchRenameSheet(urls: urls, pane: pane, browser: browser)
            case .selectMatching(let pane):
                SelectMatchingSheet(pane: pane)
            case .runCommand(let folder):
                RunCommandSheet(folder: folder, browser: browser)
            case .connect(let connection):
                ConnectSheet(browser: browser, existing: connection)
            case .sync(let left, let right):
                SyncSheet(left: left, right: right)
            case .search(let folder):
                SearchSheet(folder: folder, browser: browser)
            case .quickOpen:
                QuickOpenSheet(browser: browser)
            case .leftovers(let app, let leftovers):
                LeftoversSheet(app: app, leftovers: leftovers, browser: browser)
            }
        }
    }
}

struct BrowserToolbar: ToolbarContent {
    let browser: BrowserModel
    let settings: AppSettings

    var body: some ToolbarContent {
        let pane = browser.activePane
        let tab = browser.selectedTab

        ToolbarItemGroup(placement: .navigation) {
            Button { pane.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!pane.canGoBack)
                .help("Back")
            Button { pane.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(!pane.canGoForward)
                .help("Forward")
            Button { pane.goUp() } label: { Label("Enclosing Folder", systemImage: "chevron.up") }
                .disabled(!pane.canGoUp)
                .help("Enclosing Folder")
        }

        ToolbarItem(placement: .principal) {
            Picker("View", selection: Binding(get: { pane.viewMode }, set: { pane.viewMode = $0 })) {
                Label("List", systemImage: "list.bullet").tag(ViewMode.list)
                Label("Columns", systemImage: "rectangle.split.3x1").tag(ViewMode.columns)
            }
            .pickerStyle(.segmented)
            .help("View as List (⌥⌘1) or Columns (⌥⌘2)")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            ActivityButton()

            Button { browser.sheet = .connect(nil) } label: { Label("Connect", systemImage: "network") }
                .help("Connect to Server (⌘K)")

            SortButton(pane: pane)

            Button { browser.createFolder(in: pane) } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .help("New Folder")

            Toggle(isOn: Binding(get: { tab.isDualPane }, set: { _ in tab.toggleDualPane() })) {
                Label("Dual Pane", systemImage: "rectangle.split.2x1")
            }
            .help("Dual Pane (⌘U)")

            Toggle(isOn: Binding(get: { pane.showsHidden }, set: { pane.showsHidden = $0 })) {
                Label("Hidden Files", systemImage: pane.showsHidden ? "eye" : "eye.slash")
            }
            .help("Show Hidden Files in This Folder (⇧⌘.)")

            Button { browser.openInTerminal(browser.targetFolder(for: pane)) } label: {
                Label("Terminal", systemImage: "terminal")
            }
            .help("Open in Terminal (⇧⌘T)")

            Toggle(isOn: Binding(get: { settings.showInspector }, set: { settings.showInspector = $0 })) {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help("Inspector (⌥⌘I)")
        }
    }
}

struct GoToFolderSheet: View {
    let browser: BrowserModel
    @State private var path = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Go to Folder").font(.headline)
            TextField("Path or address, e.g. ~/Library or sftp://user@server/folder", text: $path)
                .textFieldStyle(.roundedBorder)
                .frame(width: 420)
                .onSubmit(go)
            if let error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Go", action: go)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .onAppear { path = browser.activePane.url.typedPath }
    }

    private func go() {
        error = browser.goTo(path: path, in: browser.activePane)
        if error == nil { dismiss() }
    }
}
