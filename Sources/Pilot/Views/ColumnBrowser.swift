import SwiftUI

/// Finder-style column view: one column per folder from the pane's column root down to the
/// current folder, plus a preview of the selected folder or file.
struct ColumnBrowser: View {
    let pane: PaneModel
    let tab: TabModel
    let browser: BrowserModel
    let onFocus: () -> Void
    @FocusState private var focusedColumn: URL?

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
        .onChange(of: focusedColumn) { _, column in
            if column != nil { onFocus() }
        }
        .onAppear { focusedColumn = pane.url }
    }

    private func column(_ folder: URL, index: Int, columns: [URL], chain: [URL]) -> some View {
        let items = pane.listing(of: folder)
        return List(items, selection: selection(for: folder, index: index, chain: chain)) { item in
            ColumnRow(item: item)
                .onDrag { NSItemProvider.fileDrag(item.url) }
        }
        .listStyle(.plain)
        .alternatingRowBackgrounds()
        .focused($focusedColumn, equals: folder)
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            FileContextMenu(ids: ids, folder: folder, pane: pane, tab: tab, browser: browser)
        } primaryAction: { ids in
            browser.open(ids, in: pane)
        }
        .dropDestination(for: URL.self) { urls, _ in
            browser.drop(urls, into: folder)
        }
        .onKeyPress(.rightArrow) {
            guard index + 1 < columns.count else { return .ignored }
            let next = columns[index + 1]
            if let first = pane.listing(of: next).first {
                pane.navigate(to: next, recordHistory: false)
                pane.selection = [first.id]
            }
            focusedColumn = next
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard index > 0 else { return .ignored }
            let parent = columns[index - 1]
            pane.navigate(to: parent, recordHistory: false)
            pane.selection = [folder]
            focusedColumn = parent
            return .handled
        }
        .onKeyPress(.space) {
            browser.toggleQuickLook(in: pane)
            return .handled
        }
        .onKeyPress(.return) {
            guard pane.selection.count == 1 else { return .ignored }
            browser.beginRename(in: pane)
            return .handled
        }
    }

    /// Parent columns highlight the folder on the path; picking anything in a column makes that
    /// column's folder the pane's current folder.
    private func selection(for folder: URL, index: Int, chain: [URL]) -> Binding<Set<URL>> {
        Binding(
            get: {
                if folder == pane.url { return pane.selection }
                if index + 1 < chain.count { return [chain[index + 1]] }
                return []
            },
            set: { newSelection in
                pane.navigate(to: folder, recordHistory: false)
                pane.selection = newSelection
            }
        )
    }
}

private struct ColumnRow: View {
    let item: FileItem

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.icon(for: item.url))
                .resizable()
                .frame(width: 16, height: 16)
            Text(item.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if item.isBrowsable {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(item.isHidden ? 0.55 : 1)
    }
}

private struct FileInfoColumn: View {
    let item: FileItem

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: IconCache.icon(for: item.url))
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
                    Text(item.modified.formatted(date: .abbreviated, time: .shortened))
                }
            }
            .font(.callout)
            Spacer()
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
