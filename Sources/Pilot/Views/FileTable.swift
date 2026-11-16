import SwiftUI

struct FileTable: View {
    @Bindable var pane: PaneModel
    let tab: TabModel
    let browser: BrowserModel

    @State private var layout = TableLayoutStore.shared

    var body: some View {
        Table(of: FileItem.self, selection: $pane.selection, sortOrder: $pane.sortOrder, columnCustomization: $layout.customization) {
            TableColumn("Name", value: \.name) { item in
                HStack(spacing: 6) {
                    Image(nsImage: IconCache.icon(for: item.url))
                        .resizable()
                        .frame(width: 16, height: 16)
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .opacity(item.isHidden ? 0.55 : 1)
            }
            .width(min: 180, ideal: 320)
            .customizationID("name")
            .disabledCustomizationBehavior(.visibility)

            TableColumn("Date Added", value: \.added) { item in
                dateText(item.added)
            }
            .width(min: 120, ideal: 150)
            .customizationID("dateAdded")
            .defaultVisibility(.hidden)

            TableColumn("Date Modified", value: \.modified) { item in
                dateText(item.modified)
            }
            .width(min: 120, ideal: 150)
            .customizationID("dateModified")

            TableColumn("Date Created", value: \.created) { item in
                dateText(item.created)
            }
            .width(min: 120, ideal: 150)
            .customizationID("dateCreated")
            .defaultVisibility(.hidden)

            TableColumn("Size", value: \.sortSize) { item in
                Text(sizeText(for: item))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 80)
            .customizationID("size")

            TableColumn("Kind", value: \.kind) { item in
                Text(item.kind).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 80, ideal: 130)
            .customizationID("kind")

            TableColumn("File Type", value: \.fileType) { item in
                Text(item.fileType.isEmpty ? "--" : item.fileType.uppercased())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .width(min: 50, ideal: 70)
            .customizationID("fileType")
            .defaultVisibility(.hidden)
        } rows: {
            ForEach(pane.items) { item in
                TableRow(item)
                    .itemProvider { NSItemProvider.fileDrag(item.url) }
            }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            FileContextMenu(ids: ids, folder: pane.url, pane: pane, tab: tab, browser: browser)
        } primaryAction: { ids in
            browser.open(ids, in: pane)
        }
        .dropDestination(for: URL.self) { urls, _ in
            browser.drop(urls, into: pane.url)
        }
        .onKeyPress(.space) {
            browser.toggleQuickLook(in: pane)
            return .handled
        }
        .onKeyPress(.return) {
            guard !pane.selection.isEmpty else { return .ignored }
            browser.beginBatchRename(in: pane)
            return .handled
        }
    }

    private func dateText(_ date: Date) -> some View {
        Text(date == .distantPast ? "--" : date.formatted(date: .abbreviated, time: .shortened))
            .foregroundStyle(.secondary)
    }

    private func sizeText(for item: FileItem) -> String {
        if let folderSize = item.folderSize {
            return ByteCountFormatter.string(fromByteCount: folderSize, countStyle: .file)
        }
        if item.isDirectory {
            return item.isBrowsable && AppSettings.shared.calculateFolderSizes ? "…" : "--"
        }
        return ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
    }
}

struct PathBar: View {
    let pane: PaneModel
    let browser: BrowserModel
    @State private var isEditing = false
    @State private var editedPath = ""
    @State private var error: String?
    @State private var suggestions = SuggestionPanel()

    private var crumbs: [URL] {
        var result: [URL] = []
        var current = pane.url
        while true {
            result.insert(current, at: 0)
            guard current.path != "/" else { break }
            current = current.deletingLastPathComponent()
        }
        return result
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: beginEditing) {
                Image(systemName: "character.cursor.ibeam")
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Edit POSIX Path")

            if isEditing {
                pathField
            } else {
                breadcrumbs
            }

            Text(error ?? statusText)
                .foregroundStyle(error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                .lineLimit(1)
                .layoutPriority(1)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 8)
        .frame(height: 24)
        .onChange(of: pane.url) { endEditing() }
    }

    /// Breadcrumbs; clicking the empty space after them switches to the text field.
    private var breadcrumbs: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(crumbs.enumerated()), id: \.element) { index, url in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        Button {
                            pane.navigate(to: url)
                        } label: {
                            HStack(spacing: 3) {
                                Image(nsImage: IconCache.icon(for: url))
                                    .resizable()
                                    .frame(width: 13, height: 13)
                                Text(url.displayName)
                            }
                        }
                        .buttonStyle(.borderless)
                        .dropDestination(for: URL.self) { urls, _ in
                            browser.drop(urls, into: url.normalizedFileURL)
                        }
                    }
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: beginEditing)
                        .help("Click to edit the path")
                }
                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .leading)
            }
            .defaultScrollAnchor(.trailing)
        }
    }

    private var pathField: some View {
        PathTextField(
            text: $editedPath,
            panel: suggestions,
            onCommand: handle,
            onEndEditing: endEditing
        )
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(error == nil ? Color.accentColor : .red, lineWidth: 1)
        )
        .onChange(of: editedPath) {
            error = nil
            refreshSuggestions()
        }
        .onAppear {
            suggestions.list.onPick = { go(to: $0.path) }
            refreshSuggestions()
        }
    }

    private func beginEditing() {
        let path = pane.url.path
        editedPath = path == "/" ? path : path + "/"
        error = nil
        isEditing = true
    }

    private func endEditing() {
        isEditing = false
        error = nil
    }

    private func refreshSuggestions() {
        suggestions.list.items = PathCompleter.suggestions(for: editedPath, showHidden: AppSettings.shared.showHidden)
        suggestions.list.highlighted = nil
    }

    /// Keys while editing: ↑/↓ pick a suggestion, Tab completes, Return goes, Esc cancels.
    private func handle(_ command: PathTextField.Command) -> Bool {
        let list = suggestions.list
        switch command {
        case .down:
            guard !list.items.isEmpty else { return true }
            list.highlighted = min((list.highlighted ?? -1) + 1, list.items.count - 1)
        case .up:
            if let current = list.highlighted {
                list.highlighted = current > 0 ? current - 1 : nil
            }
        case .tab:
            complete()
        case .submit:
            if let index = list.highlighted, list.items.indices.contains(index) {
                go(to: list.items[index].path)
            } else {
                go(to: editedPath)
            }
        case .cancel:
            endEditing()
        }
        return true
    }

    /// Completes to the highlighted or only suggestion, otherwise as far as all suggestions agree.
    private func complete() {
        let list = suggestions.list
        let chosen = list.highlighted.flatMap { list.items.indices.contains($0) ? list.items[$0] : nil }
            ?? (list.items.count == 1 ? list.items[0] : nil)
        if let chosen {
            editedPath = chosen.path + (chosen.isDirectory ? "/" : "")
            return
        }
        let shared = PathCompleter.commonPrefix(of: list.items.map(\.path))
        if shared.count > editedPath.count {
            editedPath = shared
        }
    }

    private func go(to path: String) {
        error = browser.goTo(path: path, in: pane)
        if error == nil { endEditing() }
    }

    private var statusText: String {
        var parts = ["\(pane.items.count) items"]
        if !pane.selection.isEmpty {
            parts[0] = "\(pane.selection.count) of \(pane.items.count) selected"
        }
        if let free = pane.availableCapacity {
            parts.append("\(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) available")
        }
        return parts.joined(separator: ", ")
    }
}
