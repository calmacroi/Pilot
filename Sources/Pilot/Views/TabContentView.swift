import QuickLook
import SwiftUI

struct TabContentView: View {
    let tab: TabModel
    let browser: BrowserModel

    var body: some View {
        Group {
            if tab.isDualPane, let right = tab.right {
                HSplitView {
                    PaneView(pane: tab.left, side: .left, tab: tab, browser: browser)
                    PaneView(pane: right, side: .right, tab: tab, browser: browser)
                }
            } else {
                PaneView(pane: tab.left, side: .left, tab: tab, browser: browser)
            }
        }
        .onChange(of: tab.activeSide) { tab.activePane.takeFocus() }
        .onAppear { DispatchQueue.main.async { tab.activePane.takeFocus() } }
    }
}

struct PaneView: View {
    @Bindable var pane: PaneModel
    let side: PaneSide
    let tab: TabModel
    let browser: BrowserModel
    @Environment(AppSettings.self) private var settings

    private var isActive: Bool { !tab.isDualPane || tab.activeSide == side }

    var body: some View {
        VStack(spacing: 0) {
            if tab.isDualPane {
                PaneHeader(pane: pane, isActive: isActive)
                    .contentShape(Rectangle())
                    .onTapGesture { tab.activeSide = side }
                Divider()
            }
            Group {
                switch pane.viewMode {
                case .list:
                    FileTable(pane: pane, tab: tab, browser: browser)
                case .columns:
                    ColumnBrowser(pane: pane, tab: tab, browser: browser)
                }
            }
            .overlay {
                    if let error = pane.errorMessage {
                        ContentUnavailableView("Can't Open Folder", systemImage: "exclamationmark.triangle", description: Text(error))
                    }
                }
            Divider()
            PathBar(pane: pane, browser: browser)
        }
        .frame(minWidth: 280)
        .quickLookPreview($pane.quickLookURL, in: pane.quickLookItems)
        .onChange(of: settings.showHidden) { pane.reload() }
        .onChange(of: settings.foldersOnTop) { pane.applySort() }
        .onChange(of: settings.calculateFolderSizes) { pane.reload() }
    }
}

private struct PaneHeader: View {
    let pane: PaneModel
    let isActive: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.icon(for: pane.url))
                .resizable()
                .frame(width: 14, height: 14)
            Text(pane.title)
                .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(isActive ? Color.accentColor.opacity(0.18) : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(isActive ? Color.accentColor : .clear).frame(height: 2)
        }
    }
}
