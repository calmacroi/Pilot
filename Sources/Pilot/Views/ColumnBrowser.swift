import SwiftUI

/// Finder-style column view: one column per folder from the pane's column root down to the
/// current folder, plus a preview of the selected folder or file.
struct ColumnBrowser: View {
    let pane: PaneModel
    let tab: TabModel
    let browser: BrowserModel
    @State private var tables = ColumnTables()

    private static let columnWidth: CGFloat = 230

    var body: some View {
        let chain = pane.columnFolders
        let columns = chain + (pane.previewFolder.map { [$0] } ?? [])
        let selectedFile = pane.selection.count == 1
            ? pane.items.first { pane.selection.contains($0.id) && !$0.isBrowsable }
            : nil

        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(columns.enumerated()), id: \.element) { index, folder in
                        column(folder, index: index, columns: columns, chain: chain)
                            .frame(width: Self.columnWidth)
                            .id(folder)
                        Divider()
                    }
                    if let selectedFile {
                        FileInfoColumn(item: selectedFile)
                            .frame(width: 260)
                            .id("info")
                    }
                }
            }
            .onChange(of: columns) { _, newColumns in
                guard let last = newColumns.last else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last, anchor: .trailing) }
            }
            .onChange(of: selectedFile?.id) { _, file in
                guard file != nil else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("info", anchor: .trailing) }
            }
        }
    }

    private func column(_ folder: URL, index: Int, columns: [URL], chain: [URL]) -> some View {
        FileListView(
            style: .column,
            folder: folder,
            items: pane.listing(of: folder),
            selection: selection(in: folder, index: index, chain: chain),
            register: { table in
                tables[folder] = table
                if folder == pane.url { pane.focusView = table }
            },
            onSelect: { select($0, in: folder) },
            onOpen: { browser.open($0, in: pane) },
            onDrop: { browser.drop($0, into: $1, copy: $2) },
            menu: { FileMenu(ids: $0, folder: folder, pane: pane, tab: tab, browser: browser).make() },
            onKey: { handle($0, index: index, columns: columns) },
            onActivate: { tab.activate(pane) }
        )
        .overlay {
            if pane.isLoading(folder) { ProgressView().controlSize(.small) }
        }
    }

    /// Parent columns highlight the folder on the path to the current one.
    private func selection(in folder: URL, index: Int, chain: [URL]) -> Set<URL> {
        if folder == pane.url { return pane.selection }
        return index + 1 < chain.count ? [chain[index + 1]] : []
    }

    /// Picking anything in a column makes that column's folder the pane's current folder.
    private func select(_ ids: Set<URL>, in folder: URL) {
        guard folder != pane.url || ids != pane.selection else { return }
        pane.navigate(to: folder, recordHistory: false)
        pane.selection = ids
    }

    private func handle(_ key: FileListView.Key, index: Int, columns: [URL]) -> Bool {
        switch key {
        case .right:
            guard index + 1 < columns.count else { return false }
            let next = columns[index + 1]
            if let first = pane.listing(of: next).first { select([first.id], in: next) }
            tables.focus(next)
        case .left:
            guard index > 0 else { return false }
            select([columns[index]], in: columns[index - 1])
            tables.focus(columns[index - 1])
        case .space, .enter, .tab:
            return browser.handle(key, in: pane)
        }
        return true
    }
}

/// The table showing each folder, for moving keyboard focus between columns.
@MainActor
private final class ColumnTables {
    private struct Weak { weak var table: FileTableView? }
    private var tables: [URL: Weak] = [:]

    subscript(folder: URL) -> FileTableView? {
        get { tables[folder]?.table }
        set { tables[folder] = Weak(table: newValue) }
    }

    func focus(_ folder: URL) {
        // The column may only appear with the next update.
        DispatchQueue.main.async {
            guard let table = self[folder] else { return }
            table.window?.makeFirstResponder(table)
        }
    }
}

private struct FileInfoColumn: View {
    let item: FileItem

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: IconCache.icon(for: item))
                .resizable()
                .frame(width: 96, height: 96)
            Text(item.name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            Text(item.kind).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text("Size").foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                }
                GridRow {
                    Text("Modified").foregroundStyle(.secondary)
                    Text(FileColumn.dateModified.text(for: item))
                }
            }
            .font(.callout)
            Spacer()
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
