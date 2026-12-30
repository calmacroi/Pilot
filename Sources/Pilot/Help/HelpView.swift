import SwiftUI

/// What the help window shows; lets menu commands open a certain topic.
@Observable
final class HelpNavigator {
    static let shared = HelpNavigator()

    var topicID: String? = "welcome"
}

/// Pilot's help: a searchable table of contents beside the chosen topic.
struct HelpView: View {
    static let windowID = "help"

    @Bindable private var navigator = HelpNavigator.shared
    @State private var search = ""

    var body: some View {
        let chapters = HelpContent.search(search)
        NavigationSplitView {
            List(selection: $navigator.topicID) {
                ForEach(chapters) { chapter in
                    Section(chapter.title) {
                        ForEach(chapter.topics) { Label($0.title, systemImage: $0.symbol).tag($0.id) }
                    }
                }
            }
            .overlay {
                if chapters.isEmpty { ContentUnavailableView.search(text: search) }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search Help")
            .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 340)
        } detail: {
            if let topic = HelpContent.topic(navigator.topicID) {
                HelpTopicView(topic: topic) { navigator.topicID = $0 }
                    .id(topic.id)
            } else {
                ContentUnavailableView("Choose a Topic", systemImage: "questionmark.circle")
            }
        }
        .frame(minWidth: 680, minHeight: 420)
        .onChange(of: search) {
            let found = HelpContent.search(search).flatMap(\.topics)
            if !search.isEmpty, let first = found.first, !found.contains(where: { $0.id == navigator.topicID }) {
                navigator.topicID = first.id
            }
        }
    }
}

struct HelpTopicView: View {
    let topic: HelpTopic
    /// Opens another topic by its id.
    let onOpen: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label(topic.title, systemImage: topic.symbol)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                ForEach(Array(topic.blocks.enumerated()), id: \.offset) { _, block in view(for: block) }
                if !topic.related.isEmpty {
                    Divider().padding(.top, 8)
                    Text("See also").font(.headline)
                    ForEach(topic.related.compactMap(HelpContent.topic)) { related in
                        Button { onOpen(related.id) } label: { Label(related.title, systemImage: related.symbol) }
                            .buttonStyle(.link)
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 620, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func view(for block: HelpBlock) -> some View {
        switch block {
        case .text(let text):
            paragraph(text)
        case .heading(let text):
            Text(text).font(.title3.bold()).padding(.top, 10).accessibilityAddTraits(.isHeader)
        case .steps(let steps):
            list(steps) { "\($0 + 1)." }
        case .bullets(let bullets):
            list(bullets) { _ in "•" }
        case .note(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).accessibilityLabel("Note")
                paragraph(text)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        case .keys(let rows):
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                ForEach(rows, id: \.action) { row in
                    GridRow {
                        Text(row.action).frame(minWidth: 260, alignment: .leading)
                        Text(row.keys).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func list(_ items: [String], marker: @escaping (Int) -> String) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                GridRow {
                    Text(marker(index)).monospacedDigit().foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    paragraph(item)
                }
            }
        }
    }

    private func paragraph(_ markdown: String) -> some View {
        Text((try? AttributedString(markdown: markdown)) ?? AttributedString(markdown))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}
