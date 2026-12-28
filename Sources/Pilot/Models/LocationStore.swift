import AppKit
import Observation
import SwiftUI

/// An entry of the sidebar's Locations section.
struct Location: Identifiable, Hashable {
    enum Kind { case disk, cloud, folder }

    let url: URL
    let kind: Kind

    var id: URL { url }

    /// Cloud folders are named like "OneDrive-Company" on disk.
    var title: String {
        guard kind == .cloud else { return url.displayName }
        if url.lastPathComponent == "com~apple~CloudDocs" { return "iCloud Drive" }
        let parts = url.lastPathComponent.split(separator: "-", maxSplits: 1).map(String.init)
        let service = parts[0] == "GoogleDrive" ? "Google Drive" : parts[0]
        return parts.count == 2 ? "\(service) – \(parts[1])" : service
    }

    var symbol: String {
        switch kind {
        case .disk: url.path == "/" ? "internaldrive" : "externaldrive"
        case .cloud: url.lastPathComponent == "com~apple~CloudDocs" ? "icloud" : "cloud"
        case .folder: "folder"
        }
    }
}

/// The sidebar's locations: disks and cloud folders found on this Mac plus folders the user added.
@Observable
final class LocationStore {
    static let shared = LocationStore()

    /// Every known location in the user's order, including the ones not shown.
    var all: [Location] {
        let found = detected
        let known = found + added.filter { url in !found.contains { $0.url == url } }.map { Location(url: $0, kind: .folder) }
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return known.enumerated()
            .sorted { (position[$0.element.url.path] ?? .max, $0.offset) < (position[$1.element.url.path] ?? .max, $1.offset) }
            .map(\.element)
    }

    /// The locations shown in the sidebar.
    var visible: [Location] { all.filter(isVisible) }

    /// Found locations the user took out of the sidebar.
    var hidden: [Location] { all.filter { !isVisible($0) } }

    private var detected: [Location] = []
    private var added: [URL] {
        didSet { defaults.set(added.map(\.path), forKey: Keys.added) }
    }
    private var hiddenPaths: Set<String> {
        didSet { defaults.set(hiddenPaths.sorted(), forKey: Keys.hidden) }
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let detect: () -> [Location]

    /// Paths in the order chosen by the user; new locations follow at the end.
    private var order: [String] {
        didSet { defaults.set(order, forKey: Keys.order) }
    }

    private enum Keys {
        static let order = "locationOrder"
        static let added = "addedLocations"
        static let hidden = "hiddenLocations"
    }

    init(defaults: UserDefaults = .standard, detect: @escaping () -> [Location] = { LocationStore.disks() + LocationStore.cloudFolders() }) {
        self.defaults = defaults
        self.detect = detect
        added = (defaults.stringArray(forKey: Keys.added) ?? []).map { URL(fileURLWithPath: $0, isDirectory: true).normalizedFileURL }
        hiddenPaths = Set(defaults.stringArray(forKey: Keys.hidden) ?? [])
        order = defaults.stringArray(forKey: Keys.order) ?? []
        detected = detect()
    }

    /// Looks again for disks and cloud folders.
    func refresh() {
        let found = detect()
        if found != detected { detected = found }
    }

    func isVisible(_ location: Location) -> Bool { !hiddenPaths.contains(location.url.path) }

    /// Shows or hides a location without forgetting it.
    func setVisible(_ isVisible: Bool, for location: Location) {
        if isVisible { hiddenPaths.remove(location.url.path) } else { hiddenPaths.insert(location.url.path) }
    }

    /// Moves entries of `all`.
    func move(from source: IndexSet, to destination: Int) {
        var paths = all.map(\.url.path)
        paths.move(fromOffsets: source, toOffset: destination)
        order = paths
    }

    /// Moves entries of `visible`; hidden locations keep their place.
    func moveVisible(from source: IndexSet, to destination: Int) {
        var shown = visible
        shown.move(fromOffsets: source, toOffset: destination)
        var next = shown.makeIterator()
        order = all.map { (isVisible($0) ? next.next() ?? $0 : $0).url.path }
    }

    /// Adds a folder, or shows it again if it is known already.
    func add(_ url: URL) {
        let url = url.normalizedFileURL
        guard url.isFileURL else { return }
        hiddenPaths.remove(url.path)
        if !all.contains(where: { $0.url == url }) { added.append(url) }
    }

    /// Takes a location out of the sidebar. Added folders are forgotten; found ones can be shown again.
    /// The folder itself is not touched.
    func remove(_ location: Location) {
        if location.kind == .folder {
            added.removeAll { $0 == location.url }
            hiddenPaths.remove(location.url.path)
        } else {
            hiddenPaths.insert(location.url.path)
        }
    }

    /// Lets the user pick folders to add.
    @MainActor
    func addFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders to show under Locations."
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(add)
    }

    private static func disks() -> [Location] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: [.skipHiddenVolumes]) ?? []
        return volumes.map { Location(url: $0.normalizedFileURL, kind: .disk) }
    }

    /// iCloud Drive and the folders cloud apps such as OneDrive, Google Drive and Dropbox register with macOS.
    private static func cloudFolders() -> [Location] {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let iCloud = library.appendingPathComponent("Mobile Documents/com~apple~CloudDocs")
        let others = (try? FileManager.default.contentsOfDirectory(
            at: library.appendingPathComponent("CloudStorage"), includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )) ?? []
        return ([iCloud] + others.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
            .map(\.normalizedFileURL)
            .filter { FileManager.default.fileExists(atPath: $0.path) && $0.hasDirectoryPath }
            .map { Location(url: $0, kind: .cloud) }
    }
}
