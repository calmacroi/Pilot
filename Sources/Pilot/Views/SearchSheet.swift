import SwiftUI

/// Finds files by name in a folder and everything below it.
struct SearchSheet: View {
    let folder: URL
    let browser: BrowserModel
    @State private var text = ""
    @State private var results: [FileItem] = []
    @State private var selection: URL?
    @State private var isSearching = false
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find in “\(folder.displayName)”").font(.headline)
            TextField("Name, or a pattern like *.pdf", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
            List(results, selection: $selection) { item in
                HStack(spacing: 6) {
                    Image(nsImage: IconCache.icon(for: item.url)).resizable().frame(width: 16, height: 16)
                    Text(item.name).lineLimit(1)
                    Spacer()
                    Text(place(of: item)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            .frame(height: 300)
            HStack {
                if isSearching { ProgressView().controlSize(.small) }
                Text(status).foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Close", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Show in Folder", action: reveal)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil && results.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 620)
        .onAppear { isFocused = true }
        .task(id: text) { await search() }
    }

    private var status: String {
        if results.isEmpty { return text.isEmpty || isSearching ? "" : "Nothing found" }
        return results.count == FileSearch.limit ? "First \(results.count) matches" : "\(results.count) found"
    }

    private func place(of item: FileItem) -> String {
        let path = item.url.deletingLastPathComponent().normalizedFileURL.path
        return path == folder.path ? "" : String(path.dropFirst(folder.path == "/" ? 1 : folder.path.count + 1))
    }

    private func search() async {
        results = []
        selection = nil
        let query = text.trimmingCharacters(in: .whitespaces)
        isSearching = false
        guard !query.isEmpty, (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
        isSearching = true
        // Showing matches in batches keeps large searches fluid.
        var batch: [FileItem] = []
        var lastUpdate = Date()
        for await item in FileSearch.results(for: query, in: folder, includesHidden: HiddenFilesStore.shows(in: folder)) {
            batch.append(item)
            if Date().timeIntervalSince(lastUpdate) > 0.1 {
                results += batch
                batch = []
                lastUpdate = Date()
            }
        }
        guard !Task.isCancelled else { return }
        results += batch
        isSearching = false
    }

    private func reveal() {
        guard let url = selection ?? results.first?.url else { return }
        browser.activePane.navigate(to: url.deletingLastPathComponent())
        browser.activePane.selection = [url]
        dismiss()
    }
}
