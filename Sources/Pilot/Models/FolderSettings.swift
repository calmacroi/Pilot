import Foundation

/// A setting remembered separately for each folder.
///
/// The value is attached to the folder itself, so it survives renaming and moving. Folders that can't
/// be written to, and those on servers, are remembered by their address in Pilot's preferences.
struct FolderSetting<Value: Codable> {
    /// Name of the extended attribute holding the value.
    let attribute: String
    /// Preferences key for folders the value can't be attached to.
    let key: String

    /// The folder's own value, or nil if it follows the default.
    func value(for folder: URL) -> Value? {
        let data = (UserDefaults.standard.dictionary(forKey: key)?[address(folder)] as? Data) ?? attached(to: folder)
        return data.flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    /// Sets the folder's own value; nil makes it follow the default again.
    func set(_ value: Value?, for folder: URL) {
        let data = value.flatMap { try? JSONEncoder().encode($0) }
        let isAttached = attach(data, to: folder)
        var remembered = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        // An empty entry hides an attached value that can't be removed.
        remembered[address(folder)] = isAttached ? nil : data ?? Data()
        UserDefaults.standard.set(remembered, forKey: key)
    }

    private func address(_ folder: URL) -> String { folder.isRemote ? folder.absoluteString : folder.path }

    private func attached(to folder: URL) -> Data? {
        guard folder.isFileURL else { return nil }
        let size = getxattr(folder.path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(folder.path, attribute, $0.baseAddress, size, 0, 0) }
        return read == size ? data : nil
    }

    private func attach(_ data: Data?, to folder: URL) -> Bool {
        guard folder.isFileURL else { return data == nil }
        guard let data else { return removexattr(folder.path, attribute, 0) == 0 || errno == ENOATTR }
        return data.withUnsafeBytes { setxattr(folder.path, attribute, $0.baseAddress, data.count, 0, 0) } == 0
    }
}

/// Remembers how each folder is sorted.
enum FolderSortStore {
    private static let setting = FolderSetting<[SortCriterion]>(attribute: "local.pilot.sort", key: "folderSortOrders")

    /// The folder's own order, or nil if it follows the default.
    static func order(for folder: URL) -> [SortCriterion]? {
        setting.value(for: folder).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Sets the folder's own order; nil makes it follow the default again.
    static func set(_ order: [SortCriterion]?, for folder: URL) {
        setting.set(order, for: folder)
        NotificationCenter.default.post(name: .pilotSortingChanged, object: nil)
    }
}

/// Remembers for each folder whether its hidden files are shown.
enum HiddenFilesStore {
    private static let setting = FolderSetting<Bool>(attribute: "local.pilot.showHidden", key: "folderShowHidden")

    /// The folder's own choice, or nil if it follows the default.
    static func choice(for folder: URL) -> Bool? { setting.value(for: folder) }

    /// Whether hidden files in this folder are shown, by its own choice or the default.
    static func shows(in folder: URL) -> Bool { choice(for: folder) ?? AppSettings.shared.showHidden }

    /// Sets the folder's own choice; nil makes it follow the default again.
    static func set(_ shows: Bool?, for folder: URL) {
        setting.set(shows, for: folder)
        NotificationCenter.default.post(name: .pilotHiddenFilesChanged, object: folder)
    }
}

extension Notification.Name {
    /// The sort order of a folder, or the default one, changed.
    static let pilotSortingChanged = Notification.Name("PilotSortingChanged")
    /// The folder given as the object shows or hides its hidden files now.
    static let pilotHiddenFilesChanged = Notification.Name("PilotHiddenFilesChanged")
}
