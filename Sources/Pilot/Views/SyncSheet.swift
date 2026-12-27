import SwiftUI

/// Compares two folders with everything in them, shows what would change and carries it out.
struct SyncSheet: View {
    let left: URL
    let right: URL
    @State private var options = SyncOptions()
    @State private var actions: [SyncAction]?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sync “\(left.displayName)” and “\(right.displayName)”").font(.headline)

            Picker("", selection: $options.direction) {
                ForEach(SyncOptions.Direction.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack(spacing: 16) {
                Toggle("Delete what's missing on the other side", isOn: $options.deletesExtras)
                    .disabled(options.direction == .both)
                Toggle("Hidden files", isOn: $options.includesHidden)
                Toggle("Ignore dates", isOn: $options.comparesSizeOnly)
                    .help("Compare by size only, for servers that don't keep dates")
            }

            Group {
                if let error {
                    ContentUnavailableView("Can't Compare", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if let actions {
                    if actions.isEmpty {
                        ContentUnavailableView("Already in Sync", systemImage: "checkmark.circle")
                    } else {
                        table(actions)
                    }
                } else {
                    ProgressView("Comparing…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 320)

            HStack {
                Text(summary).foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Sync", action: sync)
                    .keyboardShortcut(.defaultAction)
                    .disabled(actions?.contains(where: \.isEnabled) != true)
            }
        }
        .padding(20)
        .frame(width: 720)
        .task(id: options) { await compare() }
    }

    private func table(_ actions: [SyncAction]) -> some View {
        Table(actions) {
            TableColumn("") { action in
                Toggle("", isOn: isEnabled(action.id)).labelsHidden()
            }
            .width(20)
            TableColumn("Item") { action in
                Text(action.path).lineLimit(1).truncationMode(.middle).help(action.path)
            }
            TableColumn("Change") { action in
                Label(describe(action), systemImage: action.changesRight ? "arrow.right" : "arrow.left")
                    .foregroundStyle(action.kind == .delete || action.replacesNewer ? .red : .primary)
            }
            .width(min: 200, ideal: 230)
            TableColumn("Size") { action in
                Text(action.source.map { $0.isDirectory ? "--" : ByteCountFormatter.string(fromByteCount: $0.size, countStyle: .file) } ?? "--")
                    .foregroundStyle(.secondary)
            }
            .width(70)
        }
    }

    private func describe(_ action: SyncAction) -> String {
        switch action.kind {
        case .add: "Add"
        case .update: action.replacesNewer ? "Replace a newer version" : "Update"
        case .delete: action.target.isRemote ? "Delete for good" : "Move to Trash"
        }
    }

    private func isEnabled(_ id: String) -> Binding<Bool> {
        Binding(
            get: { actions?.first { $0.id == id }?.isEnabled ?? false },
            set: { value in
                guard let index = actions?.firstIndex(where: { $0.id == id }) else { return }
                actions?[index].isEnabled = value
            }
        )
    }

    private var summary: String {
        guard let enabled = actions?.filter(\.isEnabled), !enabled.isEmpty else { return "" }
        let count = { (kind: SyncAction.Kind) in enabled.filter { $0.kind == kind }.count }
        let bytes = enabled.compactMap(\.source).filter { !$0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
        return "\(count(.add)) to add, \(count(.update)) to update, \(count(.delete)) to delete · "
            + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func compare() async {
        actions = nil
        error = nil
        do {
            let plan = try await FolderSync.plan(left: left, right: right, options: options)
            if !Task.isCancelled { actions = plan }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func sync() {
        guard let actions else { return }
        TransferQueue.shared.add("Sync “\(left.displayName)” and “\(right.displayName)”", symbol: "arrow.triangle.2.circlepath") { counters in
            try await Task.detached { try await FolderSync.apply(actions, progress: counters) }.cancellableValue
            return true
        }
        dismiss()
    }
}
