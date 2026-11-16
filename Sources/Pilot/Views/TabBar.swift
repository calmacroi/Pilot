import SwiftUI

struct TabBar: View {
    let browser: BrowserModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    ForEach(browser.tabs) { tab in
                        TabButton(
                            tab: tab,
                            isSelected: tab.id == browser.selectedTabID,
                            canClose: browser.tabs.count > 1,
                            select: { browser.selectedTabID = tab.id },
                            close: { browser.closeTab(tab.id) }
                        )
                        .draggable(tab.id.uuidString)
                        .dropDestination(for: String.self) { ids, _ in
                            guard let raw = ids.first, let id = UUID(uuidString: raw) else { return false }
                            withAnimation(.snappy) { browser.moveTab(id, to: tab.id) }
                            return true
                        }
                    }
                }
                .padding(.horizontal, 4)
            }

            Button { browser.newTab() } label: {
                Image(systemName: "plus").frame(width: 28, height: 24)
            }
            .buttonStyle(.borderless)
            .help("New Tab (⌘T)")
            .padding(.trailing, 4)
        }
        .frame(height: 30)
        .background(.bar)
    }
}

private struct TabButton: View {
    let tab: TabModel
    let isSelected: Bool
    let canClose: Bool
    let select: () -> Void
    let close: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .opacity(canClose && (isHovering || isSelected) ? 1 : 0)
            .disabled(!canClose)
            .help("Close Tab (⌘W)")

            Image(nsImage: IconCache.icon(for: tab.activePane.url))
                .resizable()
                .frame(width: 14, height: 14)

            Text(tab.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            if tab.isDualPane {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 6)
        .frame(minWidth: 110, idealWidth: 180, maxWidth: 220, minHeight: 24)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(isHovering ? 0.06 : 0))
                .shadow(color: .black.opacity(isSelected ? 0.15 : 0), radius: 0.5, y: 0.5)
        )
        .foregroundStyle(isSelected ? .primary : .secondary)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { isHovering = $0 }
        .help(tab.activePane.url.path)
    }
}
