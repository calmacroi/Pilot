import Foundation
import Observation

/// User preferences shared by every window, persisted across launches.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    /// Show dotfiles and items flagged hidden in folders without their own choice.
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

    /// Sort levels of folders that have no order of their own.
    var defaultSortCriteria: [SortCriterion] {
        didSet {
            if let data = try? JSONEncoder().encode(defaultSortCriteria) {
                UserDefaults.standard.set(data, forKey: Keys.defaultSortCriteria)
            }
        }
    }

    /// Offer to remove an app's support files when the app is moved to the Trash.
    var findsAppLeftovers: Bool {
        didSet { UserDefaults.standard.set(findsAppLeftovers, forKey: Keys.findsAppLeftovers) }
    }

    /// Where file listings show color labels.
    var labelStyle: LabelStyle {
        didSet { UserDefaults.standard.set(labelStyle.rawValue, forKey: Keys.labelStyle) }
    }

    /// Color the icons of labeled folders.
    var tintsFolderIcons: Bool {
        didSet { UserDefaults.standard.set(tintsFolderIcons, forKey: Keys.tintsFolderIcons) }
    }

    /// The sidebar's sections from top to bottom; always contains each one once.
    var sidebarOrder: [SidebarSection] {
        didSet { UserDefaults.standard.set(sidebarOrder.map(\.rawValue), forKey: Keys.sidebarOrder) }
    }

    /// How much of what is behind the window shows through the sidebar, in percent: 0 is solid,
    /// 100 the full effect macOS offers.
    var sidebarTransparency: Int {
        didSet { UserDefaults.standard.set(sidebarTransparency, forKey: Keys.sidebarTransparency) }
    }

    /// Colors the user chose, offered after Finder's own.
    var customLabels: [FileLabel] {
        didSet { UserDefaults.standard.set(customLabels.compactMap(\.hex), forKey: Keys.customLabels) }
    }

    /// Every color on offer, followed by those of `used` that are no longer among them.
    func labels(including used: [FileLabel] = []) -> [FileLabel] {
        (FileLabel.standard + customLabels + used).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private enum Keys {
        static let customLabels = "customLabels"
        static let sidebarTransparency = "sidebarTransparency"
        static let sidebarOrder = "sidebarOrder"
        static let labelStyle = "labelStyle"
        static let tintsFolderIcons = "tintsFolderIcons"
        static let findsAppLeftovers = "findsAppLeftovers"
        static let defaultSortCriteria = "defaultSortCriteria"
        static let showHidden = "showHidden"
        static let foldersOnTop = "foldersOnTop"
        static let defaultViewMode = "defaultViewMode"
        static let calculateFolderSizes = "calculateFolderSizes"
        static let showInspector = "showInspector"
        static let terminalBundleID = "terminalBundleID"
    }

    init(defaults: UserDefaults = .standard) {
        sidebarOrder = SidebarSection.order(from: defaults.stringArray(forKey: Keys.sidebarOrder) ?? [])
        sidebarTransparency = min(max(defaults.object(forKey: Keys.sidebarTransparency) as? Int ?? 100, 0), 100)
        customLabels = (defaults.stringArray(forKey: Keys.customLabels) ?? []).compactMap(FileLabel.init(hex:))
        labelStyle = defaults.string(forKey: Keys.labelStyle).flatMap(LabelStyle.init(rawValue:)) ?? .row
        tintsFolderIcons = defaults.object(forKey: Keys.tintsFolderIcons) as? Bool ?? true
        findsAppLeftovers = defaults.object(forKey: Keys.findsAppLeftovers) as? Bool ?? true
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

/// A section of the sidebar, in the standard order.
enum SidebarSection: String, CaseIterable, Identifiable {
    case favorites, servers, recent, locations

    var id: String { rawValue }

    var title: String {
        switch self {
        case .favorites: "Favorites"
        case .servers: "Servers"
        case .recent: "Recent"
        case .locations: "Locations"
        }
    }

    var symbol: String {
        switch self {
        case .favorites: "star"
        case .servers: "server.rack"
        case .recent: "clock"
        case .locations: "externaldrive"
        }
    }

    /// The saved order, completed with sections it doesn't mention.
    static func order(from saved: [String]) -> [SidebarSection] {
        (saved.compactMap(SidebarSection.init(rawValue:)) + allCases).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// How a pane presents its folder.
enum ViewMode: String, CaseIterable {
    case list
    case columns
}
