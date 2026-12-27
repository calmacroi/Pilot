import SwiftUI

/// Toolbar button that opens the multi-level sort editor for the active pane.
struct SortButton: View {
    let pane: PaneModel
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .help("Sort By…")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            SortEditor(pane: pane)
        }
    }
}

/// Says how the pane's folder is sorted; a click opens the editor.
struct SortStatus: View {
    let pane: PaneModel
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Text(pane.sortCriteria.map { "\($0.key.title) \($0.ascending ? "↑" : "↓")" }.joined(separator: ", "))
                .lineLimit(1)
                .foregroundStyle(pane.hasOwnSort ? Color.accentColor : .secondary)
        }
        .buttonStyle(.borderless)
        .help(pane.hasOwnSort ? "This folder's own sort order" : "Default sort order")
        .popover(isPresented: $isPresented, arrowEdge: .top) { SortEditor(pane: pane) }
    }
}

/// Edits a pane's sort levels: the first row has the highest priority, later rows break ties.
struct SortEditor: View {
    @Bindable var pane: PaneModel
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        let unused = SortKey.allCases.filter { key in !pane.sortCriteria.contains { $0.key == key } }

        VStack(alignment: .leading, spacing: 10) {
            Text("Sort “\(pane.title)” By").font(.headline).lineLimit(1)
            Text(pane.hasOwnSort ? "This folder has its own order, which Pilot remembers." : "This folder uses the default order. Changes apply only to this folder.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Text("Highest priority first. Later levels only decide between items that tie on the ones above.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List {
                ForEach(Array(pane.sortCriteria.enumerated()), id: \.element.id) { index, criterion in
                    row(index: index, criterion: criterion)
                }
                .onMove { pane.sortCriteria.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.bordered)
            .frame(height: CGFloat(max(pane.sortCriteria.count, 1)) * 30 + 8)

            HStack {
                Menu("Add Level") {
                    ForEach(unused) { key in
                        Button(key.title) { pane.sortCriteria.append(SortCriterion(key)) }
                    }
                }
                .fixedSize()
                .disabled(unused.isEmpty)
                Spacer()
                Button("Use Default") { pane.useDefaultSort() }
                    .disabled(!pane.hasOwnSort)
                    .help("Sort this folder like all folders without their own order")
                Button("Make Default") { pane.makeSortDefault() }
                    .disabled(pane.sortCriteria == settings.defaultSortCriteria)
                    .help("Use this order for every folder without its own")
            }

            Divider()
            Toggle("Folders always on top", isOn: $settings.foldersOnTop)
        }
        .padding(14)
        .frame(width: 400)
    }

    private func row(index: Int, criterion: SortCriterion) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
            Text("\(index + 1).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 20, alignment: .trailing)
            Picker("", selection: keyBinding(at: index)) {
                ForEach(SortKey.allCases) { key in
                    Text(key.title)
                        .tag(key)
                        .disabled(key != criterion.key && pane.sortCriteria.contains { $0.key == key })
                }
            }
            .labelsHidden()
            .frame(width: 130)
            Picker("", selection: directionBinding(at: index)) {
                Text(criterion.key.directionTitles.ascending).tag(true)
                Text(criterion.key.directionTitles.descending).tag(false)
            }
            .labelsHidden()
            .frame(width: 125)
            Spacer(minLength: 0)
            Button {
                pane.sortCriteria.remove(at: index)
            } label: {
                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(pane.sortCriteria.count == 1)
            .help("Remove Level")
        }
    }

    private func keyBinding(at index: Int) -> Binding<SortKey> {
        Binding(
            get: { pane.sortCriteria.indices.contains(index) ? pane.sortCriteria[index].key : .name },
            set: { key in
                guard pane.sortCriteria.indices.contains(index), !pane.sortCriteria.contains(where: { $0.key == key }) else { return }
                pane.sortCriteria[index] = SortCriterion(key)
            }
        )
    }

    private func directionBinding(at index: Int) -> Binding<Bool> {
        Binding(
            get: { pane.sortCriteria.indices.contains(index) ? pane.sortCriteria[index].ascending : true },
            set: { if pane.sortCriteria.indices.contains(index) { pane.sortCriteria[index].ascending = $0 } }
        )
    }
}
