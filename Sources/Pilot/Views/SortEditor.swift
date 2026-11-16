import Observation
import SwiftUI

/// Which list columns are shown, their order and widths; shared by all panes and remembered.
@Observable
final class TableLayoutStore {
    static let shared = TableLayoutStore()
    private static let key = "tableColumnCustomization"

    var customization: TableColumnCustomization<FileItem> {
        didSet {
            if let data = try? JSONEncoder().encode(customization) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
        }
    }

    init() {
        customization = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(TableColumnCustomization<FileItem>.self, from: $0) } ?? .init()
    }
}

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

/// Edits a pane's sort levels: the first row has the highest priority, later rows break ties.
struct SortEditor: View {
    @Bindable var pane: PaneModel
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        let unused = SortKey.allCases.filter { key in !pane.sortCriteria.contains { $0.key == key } }

        VStack(alignment: .leading, spacing: 10) {
            Text("Sort By").font(.headline)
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
                Button("Reset") { pane.sortCriteria = SortCriterion.defaultOrder }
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
