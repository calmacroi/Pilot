import AppKit
import SwiftUI

struct SidebarView: View {
    let browser: BrowserModel
    private let store = SidebarStore.shared
    private let connections = ConnectionStore.shared
    private let sessions = RemoteSessions.shared
    @State private var volumes: [URL] = SidebarView.mountedVolumes()
    @State private var showsRecents = true

    var body: some View {
        // The Drop Stack sits below the list, not in a safe-area inset: an inset overlaps the
        // list's scroll view, which then receives the drops instead of the shelf.
        VStack(spacing: 0) {
            sidebarList
            Divider()
            DropStackView(browser: browser)
                .padding(8)
        }
    }

    private var sidebarList: some View {
        List {
            Section("Favorites") {
                ForEach(store.favorites, id: \.self) { url in
                    row(url, symbol: SidebarStore.symbol(for: url))
                        .contextMenu {
                            Button("Open in New Tab") { browser.newTab(at: url) }
                            Button("Open in Terminal") { browser.openInTerminal(url) }
                            Divider()
                            Button("Remove from Sidebar") { store.removeFavorite(url) }
                        }
                }
                .onMove { store.moveFavorites(from: $0, to: $1) }
            }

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

            Section("Locations") {
                ForEach(volumes, id: \.self) { url in
                    row(url, symbol: url.path == "/" ? "internaldrive" : "externaldrive")
                }
            }
        }
        .listStyle(.sidebar)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            volumes = Self.mountedVolumes()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            volumes = Self.mountedVolumes()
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

    private func row(_ url: URL, symbol: String) -> some View {
        let isCurrent = browser.activePane.url == url
        return Button {
            browser.activePane.navigate(to: url)
        } label: {
            Label(url.displayName, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fontWeight(isCurrent ? .semibold : .regular)
        .listRowBackground(isCurrent ? Color.accentColor.opacity(0.15).clipShape(RoundedRectangle(cornerRadius: 5)) : nil)
        .help(url.path)
        .dropDestination(for: URL.self) { urls, _ in
            browser.drop(urls, into: url)
        }
    }

    private static func mountedVolumes() -> [URL] {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        return volumes.map(\.normalizedFileURL)
    }
}
