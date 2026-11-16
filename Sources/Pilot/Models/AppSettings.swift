import Foundation
import Observation

/// User preferences shared by every window, persisted across launches.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    /// Show dotfiles and items flagged hidden.
    var showHidden: Bool {
        didSet { UserDefaults.standard.set(showHidden, forKey: Keys.showHidden) }
    }

    /// List folders before files regardless of the sort column.
    var foldersOnTop: Bool {
        didSet { UserDefaults.standard.set(foldersOnTop, forKey: Keys.foldersOnTop) }
    }

    /// View mode for newly opened panes; follows the mode the user last picked.
    var defaultViewMode: ViewMode {
        didSet { UserDefaults.standard.set(defaultViewMode.rawValue, forKey: Keys.defaultViewMode) }
    }

    /// Compute and show the size of folders in list view.
    var calculateFolderSizes: Bool {
        didSet { UserDefaults.standard.set(calculateFolderSizes, forKey: Keys.calculateFolderSizes) }
    }

    /// Show the inspector panel beside the file listing.
    var showInspector: Bool {
        didSet { UserDefaults.standard.set(showInspector, forKey: Keys.showInspector) }
    }

    /// Bundle identifier of the terminal app used by "Open in Terminal".
    var terminalBundleID: String {
        didSet { UserDefaults.standard.set(terminalBundleID, forKey: Keys.terminalBundleID) }
    }

    /// Sort levels for newly opened panes; follows the sort the user last picked.
    var defaultSortCriteria: [SortCriterion] {
        didSet {
            if let data = try? JSONEncoder().encode(defaultSortCriteria) {
                UserDefaults.standard.set(data, forKey: Keys.defaultSortCriteria)
            }
        }
    }

    private enum Keys {
        static let defaultSortCriteria = "defaultSortCriteria"
        static let showHidden = "showHidden"
        static let foldersOnTop = "foldersOnTop"
        static let defaultViewMode = "defaultViewMode"
        static let calculateFolderSizes = "calculateFolderSizes"
        static let showInspector = "showInspector"
        static let terminalBundleID = "terminalBundleID"
    }

    init(defaults: UserDefaults = .standard) {
        calculateFolderSizes = defaults.bool(forKey: Keys.calculateFolderSizes)
        showInspector = defaults.bool(forKey: Keys.showInspector)
        terminalBundleID = defaults.string(forKey: Keys.terminalBundleID) ?? "com.apple.Terminal"
        showHidden = defaults.bool(forKey: Keys.showHidden)
        foldersOnTop = defaults.object(forKey: Keys.foldersOnTop) as? Bool ?? true
        defaultSortCriteria = defaults.data(forKey: Keys.defaultSortCriteria)
            .flatMap { try? JSONDecoder().decode([SortCriterion].self, from: $0) } ?? SortCriterion.defaultOrder
        defaultViewMode = defaults.string(forKey: Keys.defaultViewMode).flatMap(ViewMode.init(rawValue:)) ?? .list
    }
}

/// How a pane presents its folder.
enum ViewMode: String, CaseIterable {
    case list
    case columns
}
