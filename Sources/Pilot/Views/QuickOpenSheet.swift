import SwiftUI

/// Jumps to folders and servers and runs commands by typing a few letters.
struct QuickOpenSheet: View {
    let browser: BrowserModel
    @State private var text = ""
    @State private var highlighted = 0
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    struct Entry: Identifiable {
        let title: String
        let detail: String
        let symbol: String
        let run: @MainActor () -> Void
        var id: String { symbol + title + detail }
    }

    var body: some View {
        let matches = Self.matches(entries, text)
        VStack(spacing: 0) {
            TextField("Go to a folder or server, or run a command", text: $text)
                .textFieldStyle(.plain)
                .font(.title3)
                .padding(14)
                .focused($isFocused)
                .onSubmit { if matches.indices.contains(highlighted) { run(matches[highlighted]) } }
                .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, matches.count - 1); return .handled }
                .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                .onExitCommand { dismiss() }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { index, entry in
                            row(entry, isHighlighted: index == highlighted)
                                .id(index)
                                .onTapGesture { run(entry) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: highlighted) { proxy.scrollTo(highlighted) }
            }
            .frame(height: 300)
        }
        .frame(width: 540)
        .onAppear { isFocused = true }
        .onChange(of: text) { highlighted = 0 }
    }

    private func row(_ entry: Entry, isHighlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.symbol).frame(width: 20)
            Text(entry.title).lineLimit(1)
            Spacer()
            Text(entry.detail).font(.caption).opacity(0.7).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .foregroundStyle(isHighlighted ? Color.white : Color.primary)
        .background(RoundedRectangle(cornerRadius: 6).fill(isHighlighted ? Color.accentColor : .clear))
        .contentShape(Rectangle())
    }

    private func run(_ entry: Entry) {
        dismiss()
        // Commands may open a sheet themselves, which needs this one to be gone.
        DispatchQueue.main.async { entry.run() }
    }

    /// Entries whose title or detail contain the typed letters in order, best matches first.
    static func matches(_ entries: [Entry], _ text: String) -> [Entry] {
        let query = text.lowercased().filter { !$0.isWhitespace }
        guard !query.isEmpty else { return entries }
        func score(_ entry: Entry) -> Int? {
            let title = entry.title.lowercased()
            if title.hasPrefix(text.lowercased()) { return 0 }
            if title.contains(text.lowercased()) { return 1 }
            if isSubsequence(query, of: title) { return 2 }
            return entry.detail.lowercased().contains(text.lowercased()) ? 3 : nil
        }
        return entries.enumerated()
            .compactMap { index, entry in score(entry).map { ($0, index, entry) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .map(\.2)
    }

    private static func isSubsequence(_ query: String, of text: String) -> Bool {
        var rest = query[...]
        for character in text where character == rest.first { rest.removeFirst() }
        return rest.isEmpty
    }

    private var entries: [Entry] {
        let pane = browser.activePane
        let folder = { (url: URL, symbol: String) in
            Entry(title: url.displayName, detail: url.path, symbol: symbol) {
                if url.hasDirectoryPath { pane.navigate(to: url) } else { NSWorkspace.shared.open(url) }
            }
        }
        let command = { (title: String, symbol: String, run: @escaping @MainActor () -> Void) in
            Entry(title: title, detail: "Command", symbol: symbol, run: run)
        }
        let favorites = SidebarStore.shared.favorites
        return favorites.map { folder($0, SidebarStore.symbol(for: $0)) }
            + ConnectionStore.shared.connections.map { connection in
                Entry(title: connection.title, detail: "sftp://\(connection.key)", symbol: "server.rack") { browser.openConnection(connection) }
            }
            + SidebarStore.shared.recents.filter { !favorites.contains($0) }.map { folder($0, "clock") }
            + [
                command("Connect to Server", "network") { browser.sheet = .connect(nil) },
                command("Sync Panes", "arrow.triangle.2.circlepath") { browser.prepareSync() },
                command("Compare Panes", "square.split.2x1") { browser.comparePanes() },
                command("Find in Subfolders", "magnifyingglass") { browser.sheet = .search(browser.targetFolder(for: pane)) },
                command("Select Matching", "checklist") { browser.sheet = .selectMatching(pane) },
                command("Rename", "pencil") { browser.beginBatchRename(in: pane) },
                command("New Folder", "folder.badge.plus") { browser.createFolder(in: pane) },
                command("New Tab", "plus.square") { browser.newTab() },
                command("Dual Pane", "rectangle.split.2x1") { browser.selectedTab.toggleDualPane() },
                command("Sync Browsing", "link") { browser.selectedTab.syncsBrowsing.toggle() },
                command("Show Hidden Files", "eye") { pane.showsHidden.toggle() },
                command("Open in Terminal", "terminal") { browser.openInTerminal(browser.targetFolder(for: pane)) },
                command("Refresh", "arrow.clockwise") { pane.reload() },
            ]
    }
}

/// Lists what a removed app left in the Library and removes the checked items.
struct LeftoversSheet: View {
    let app: String
    let leftovers: [AppLeftover]
    let browser: BrowserModel
    @State private var checked: Set<URL> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("“\(app)” left files behind").font(.headline)
            Text("Checked items carry the app's exact identifier. The others only have a similar name and may belong to a different app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(leftovers) { item in
                Toggle(isOn: Binding(
                    get: { checked.contains(item.url) },
                    set: { if $0 { checked.insert(item.url) } else { checked.remove(item.url) } }
                )) {
                    Text((item.url.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(height: 220)
            HStack {
                Spacer()
                Button("Keep All", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Move \(checked.count) to Trash") {
                    browser.trash(leftovers.map(\.url).filter(checked.contains))
                    dismiss()
                }
                .disabled(checked.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { checked = Set(leftovers.filter(\.isCertain).map(\.url)) }
    }
}
