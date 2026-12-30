import AppKit
import SwiftUI

struct SidebarView: View {
    let browser: BrowserModel
    private let store = SidebarStore.shared
    private let connections = ConnectionStore.shared
    private let sessions = RemoteSessions.shared
    private let locations = LocationStore.shared
    @Environment(\.openSettings) private var openSettings
    @Environment(AppSettings.self) private var settings
    @State private var showsRecents = true
    @State private var isHeaderTargeted = false
    /// Colors of the shown entries, read only when they may have changed.
    @State private var labels: [URL: FileLabel] = [:]

    var body: some View {
        // The Drop Stack sits below the list, not in a safe-area inset: an inset overlaps the
        // list's scroll view, which then receives the drops instead of the shelf.
        VStack(spacing: 0) {
            sidebarList
            Divider()
            DropStackView(browser: browser)
                .padding(8)
        }
        .background {
            Color(nsColor: .windowBackgroundColor)
                .opacity(1 - Double(settings.sidebarTransparency) / 100)
                .ignoresSafeArea()
        }
    }

    private var sidebarList: some View {
        List {
            ForEach(settings.sidebarOrder) { section in
                switch section {
                case .favorites: favoritesSection
                case .servers: serversSection
                case .recent: recentSection
                case .locations: locationsSection
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            locations.refresh()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            locations.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            locations.refresh()
            readLabels()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pilotLabelsChanged)) { _ in readLabels() }
        .onChange(of: shownURLs, initial: true) { readLabels() }
    }

    private var favoritesSection: some View {
        Section {
            ForEach(store.favorites, id: \.self) { url in
                row(url, symbol: SidebarStore.symbol(for: url), takesDrops: false)
                    .contextMenu {
                        if url.hasDirectoryPath {
                            Button("Open in New Tab") { browser.newTab(at: url) }
                            Button("Open in Terminal") { browser.openInTerminal(url) }
                        } else {
                            Button("Show in Finder") { browser.revealInFinder([url]) }
                        }
                        Divider()
                        Button("Remove from Sidebar") { store.removeFavorite(url) }
                    }
            }
            .onMove { store.moveFavorites(from: $0, to: $1) }
            .dropDestination(for: URL.self) { urls, index in
                // Several files arrive in no particular order.
                store.insertFavorites(urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }, at: index)
            }
        } header: {
            // The list itself refuses drops on section headers.
            Text("Favorites")
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay {
                    FileDropArea(isTargeted: $isHeaderTargeted, onDrop: { store.insertFavorites($0, at: 0) }) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.accentColor.opacity(isHeaderTargeted ? 0.25 : 0))
                            .frame(height: 28)
                    }
                }
        }
    }

    private var serversSection: some View {
        Section("Servers") {
            ForEach(connections.connections) { connection in
                serverRow(connection)
            }
            .onMove { connections.move(from: $0, to: $1) }
            Button { browser.sheet = .connect(nil) } label: {
                Label("Connect…", systemImage: "plus")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var recentSection: some View {
        Section(isExpanded: $showsRecents) {
            ForEach(store.recents.prefix(8), id: \.self) { url in
                row(url, symbol: "clock")
                    .contextMenu {
                        Button("Add to Sidebar") { store.addFavorite(url) }
                        Button("Open in New Tab") { browser.newTab(at: url) }
                        Divider()
                        Button("Clear Recents") { store.clearRecents() }
                    }
            }
        } header: {
            Text("Recent")
        }
    }

    private var locationsSection: some View {
        Section {
            ForEach(locations.visible) { location in
                row(location.url, title: location.title, symbol: location.symbol)
                    .contextMenu {
                        Button("Open in New Tab") { browser.newTab(at: location.url) }
                        Button("Open in Terminal") { browser.openInTerminal(location.url) }
                        Divider()
                        Button("Remove from Locations") { locations.remove(location) }
                        Divider()
                        locationCommands
                    }
            }
            .onMove { locations.moveVisible(from: $0, to: $1) }
        } header: {
            HStack {
                Text("Locations")
                Spacer()
                Menu { locationCommands } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Add or configure locations")
                    .accessibilityLabel("Add or configure locations")
            }
        }
    }

    @ViewBuilder
    private var locationCommands: some View {
        Button("Add Folder…") { locations.addFromPanel() }
        if !locations.hidden.isEmpty {
            Menu("Show Again") {
                ForEach(locations.hidden) { location in
                    Button(location.title) { locations.setVisible(true, for: location) }
                }
            }
        }
        Button("Configure Locations…") {
            UserDefaults.standard.set(SettingsTab.sidebar.rawValue, forKey: SettingsTab.key)
            openSettings()
        }
    }

    private func serverRow(_ connection: RemoteConnection) -> some View {
        let status = sessions.status[connection.key]
        return Button { browser.openConnection(connection) } label: {
            HStack {
                Label(connection.title, systemImage: "server.rack")
                Spacer()
                if status == .connecting { ProgressView().controlSize(.mini) }
                if status == .connected {
                    Circle().fill(.green).frame(width: 7, height: 7).accessibilityLabel("Connected")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("sftp://\(connection.key)")
        .contextMenu {
            Button("Open in New Tab") { browser.newTab(); browser.openConnection(connection) }
            Button("Open in Terminal") { browser.openInTerminal(connection.url(path: "/")) }
            Button("Disconnect") { browser.disconnect(connection) }.disabled(status == nil)
            Divider()
            Button("Edit…") { browser.sheet = .connect(connection) }
            Button("Forget Password") { RemoteKeychain.removeSecret(for: connection.key) }
            Button("Remove from Sidebar") { connections.remove(connection) }
        }
    }

    @ViewBuilder
    private func rowBackground(isCurrent: Bool, color: Color?) -> some View {
        if isCurrent || color != nil {
            RoundedRectangle(cornerRadius: 5)
                .fill(color ?? Color.accentColor.opacity(0.15))
                .strokeBorder(isCurrent && color != nil ? Color.primary.opacity(0.5) : .clear, lineWidth: 1)
                .padding(.horizontal, color == nil ? 0 : 6)
                .padding(.vertical, color == nil ? 0 : 1)
        }
    }

    private var shownURLs: Set<URL> {
        Set(store.favorites + store.recents.prefix(8) + locations.visible.map(\.url))
    }

    private func readLabels() {
        var found: [URL: FileLabel] = [:]
        // New URLs, because the shown ones may still hold values from before the change.
        for url in shownURLs { found[url] = FileLabelStore.label(of: URL(fileURLWithPath: url.path)) }
        if found != labels { labels = found }
    }

    /// `takesDrops`: whether files dropped on the row go into its folder.
    @ViewBuilder
    private func row(_ url: URL, title: String? = nil, symbol: String, takesDrops: Bool = true) -> some View {
        let isCurrent = browser.activePane.url == url
        let color = labels[url].map { Color(nsColor: $0.color) }
        let textColor = labels[url].map { Color(nsColor: $0.textColor) }
        let button = Button {
            if url.hasDirectoryPath { browser.activePane.openAsRoot(url) } else { NSWorkspace.shared.open(url) }
        } label: {
            Label {
                Text(title ?? url.displayName)
                    .foregroundStyle((settings.labelStyle == .off ? nil : textColor) ?? .primary)
                    .padding(.horizontal, 5)
                    .background((settings.labelStyle == .name ? color : nil) ?? .clear, in: Capsule())
                    .padding(.horizontal, -5)
            } icon: {
                // On a row of the same color a colored line icon would hardly show.
                if settings.tintsFolderIcons, settings.labelStyle != .row, let color {
                    Image(systemName: symbol).foregroundStyle(color)
                } else {
                    Image(systemName: symbol).foregroundStyle((settings.labelStyle == .row ? textColor : nil) ?? .primary)
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fontWeight(isCurrent ? .semibold : .regular)
        .listRowBackground(rowBackground(isCurrent: isCurrent, color: settings.labelStyle == .row ? color : nil))
        .help(url.path)
        if takesDrops {
            button.dropDestination(for: URL.self) { urls, _ in browser.drop(urls, into: url) }
        } else {
            button
        }
    }
}
