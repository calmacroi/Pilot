import Foundation
import Observation

/// The user's sidebar favorites and recently visited folders, shared by all windows.
@Observable
final class SidebarStore {
    static let shared = SidebarStore()

    /// Favorite folders and files in sidebar order.
    private(set) var favorites: [URL] {
        didSet { save(favorites, key: Keys.favorites) }
    }

    /// Recently visited folders, most recent first.
    private(set) var recents: [URL] {
        didSet { save(recents, key: Keys.recents) }
    }

    private static let maxRecents = 12

    private enum Keys {
        static let favorites = "sidebarFavorites"
        static let recents = "recentFolders"
    }

    init(defaults: UserDefaults = .standard) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let defaultFavorites = [
            URL(fileURLWithPath: "/Applications"), home,
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"),
        ].filter { fm.fileExists(atPath: $0.path) }

        favorites = Self.load(Keys.favorites, defaults) ?? defaultFavorites.map(\.normalizedFileURL)
        recents = (Self.load(Keys.recents, defaults) ?? []).filter { fm.fileExists(atPath: $0.path) }
    }

    func addFavorite(_ url: URL) {
        let url = url.normalizedFileURL
        guard url.isFileURL, !favorites.contains(url) else { return }
        favorites.append(url)
    }

    /// Puts dropped files and folders at this position; ones that are favorites already move there.
    /// Returns whether there was anything to add. Items on servers can't be favorites.
    @discardableResult
    func insertFavorites(_ urls: [URL], at index: Int) -> Bool {
        var added: [URL] = []
        for url in urls.map({ $0.resolvedFileURL.normalizedFileURL })
        where url.isFileURL && !added.contains(url) && FileManager.default.fileExists(atPath: url.path) {
            added.append(url)
        }
        guard !added.isEmpty else { return false }
        let index = min(max(index, 0), favorites.count)
        let before = favorites[..<index].filter { !added.contains($0) }
        let after = favorites[index...].filter { !added.contains($0) }
        favorites = before + added + after
        return true
    }

    func removeFavorite(_ url: URL) {
        favorites.removeAll { $0 == url }
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        favorites.move(fromOffsets: source, toOffset: destination)
    }

    /// Records a visit; the folder moves to the top of the recents.
    func recordVisit(_ url: URL) {
        guard url.isFileURL else { return }
        var updated = recents.filter { $0 != url }
        updated.insert(url, at: 0)
        recents = Array(updated.prefix(Self.maxRecents))
    }

    func clearRecents() {
        recents = []
    }

    /// SF Symbol for a sidebar entry.
    static func symbol(for url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.normalizedFileURL
        switch url {
        case home: return "house"
        case URL(fileURLWithPath: "/Applications").normalizedFileURL: return "square.grid.2x2"
        case home.appendingPathComponent("Desktop").normalizedFileURL: return "menubar.dock.rectangle"
        case home.appendingPathComponent("Documents").normalizedFileURL: return "doc"
        case home.appendingPathComponent("Downloads").normalizedFileURL: return "arrow.down.circle"
        default:
            if url.path.hasSuffix("com~apple~CloudDocs") { return "icloud" }
            return url.hasDirectoryPath ? "folder" : "doc"
        }
    }

    private func save(_ urls: [URL], key: String) {
        UserDefaults.standard.set(urls.map(\.path), forKey: key)
    }

    private static func load(_ key: String, _ defaults: UserDefaults) -> [URL]? {
        defaults.stringArray(forKey: key)?.map { URL(fileURLWithPath: $0).normalizedFileURL }
    }
}

/// Path Finder-style shelf: collect files from anywhere, then copy or move them all at once.
@Observable
final class DropStack {
    static let shared = DropStack()

    private(set) var items: [URL] {
        didSet { UserDefaults.standard.set(items.map(\.path), forKey: Self.key) }
    }

    private static let key = "dropStack"

    init(defaults: UserDefaults = .standard) {
        items = (defaults.stringArray(forKey: Self.key) ?? [])
            .map { URL(fileURLWithPath: $0) }
            .compactMap(Self.validated)
    }

    /// Adds existing files; non-file URLs, empty paths and the root folder are ignored.
    func add(_ urls: [URL]) {
        var updated = items
        for url in urls.compactMap(Self.validated) where !updated.contains(url) {
            updated.append(url)
        }
        items = updated
    }

    /// The normalized URL to store, or nil for anything that isn't a real file or folder.
    /// The root folder is rejected because an unreadable drop used to turn into "/".
    private static func validated(_ url: URL) -> URL? {
        let url = url.resolvedFileURL
        guard url.isFileURL, !url.relativePath.isEmpty, !url.path.isEmpty, url.path != "/",
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.normalizedFileURL
    }

    func remove(_ url: URL) {
        items.removeAll { $0 == url }
    }

    func clear() {
        items = []
    }

    /// Drops entries whose files were moved or deleted elsewhere.
    func pruneMissing() {
        let existing = items.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing != items { items = existing }
    }
}
