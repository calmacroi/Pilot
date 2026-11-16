import Foundation
import Observation

enum PaneSide: Hashable {
    case left, right
}

/// A browser tab: one pane, or two side by side in dual-pane mode.
@Observable
final class TabModel: Identifiable {
    let id = UUID()
    let left: PaneModel
    /// Created the first time dual-pane mode is switched on.
    private(set) var right: PaneModel?
    private(set) var isDualPane = false
    /// The pane that menu commands and the sidebar act on.
    var activeSide: PaneSide = .left

    init(url: URL) {
        left = PaneModel(url: url)
    }

    var activePane: PaneModel {
        if isDualPane, activeSide == .right, let right { return right }
        return left
    }

    var title: String { activePane.title }

    /// The pane on the other side of `pane`, when dual-pane mode is on.
    func pane(oppositeTo pane: PaneModel) -> PaneModel? {
        guard isDualPane, let right else { return nil }
        return pane === left ? right : left
    }

    func contains(_ pane: PaneModel) -> Bool {
        pane === left || pane === right
    }

    func toggleDualPane() {
        if right == nil {
            right = PaneModel(url: left.url)
        }
        isDualPane.toggle()
        if !isDualPane {
            activeSide = .left
        }
    }
}
