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

    /// While on, opening a folder in one pane opens the folder of the same name in the other.
    var syncsBrowsing = false {
        didSet { if syncsBrowsing, !isDualPane { toggleDualPane() } }
    }
    @ObservationIgnored private var isMirroring = false

    init(url: URL) {
        left = PaneModel(url: url)
        follow(left)
    }

    /// Makes a pane the one commands act on.
    func activate(_ pane: PaneModel) {
        let side: PaneSide = pane === right ? .right : .left
        if activeSide != side { activeSide = side }
    }

    private func follow(_ pane: PaneModel) {
        pane.onNavigate = { [weak self, weak pane] old, new in
            guard let self, let pane else { return }
            mirror(pane, from: old, to: new)
        }
    }

    private func mirror(_ pane: PaneModel, from old: URL, to new: URL) {
        guard syncsBrowsing, !isMirroring, let other = self.pane(oppositeTo: pane) else { return }
        isMirroring = true
        defer { isMirroring = false }
        if old != new, old.isInside(new) {
            // Up by as many levels as here.
            var target = other.url
            for _ in 0..<(old.pathComponents.count - new.pathComponents.count) { target = target.deletingLastPathComponent() }
            other.navigate(to: target)
        } else if new.isInside(old) {
            let below = new.pathComponents.dropFirst(old.pathComponents.count)
            let target = below.reduce(other.url) { $0.child($1) }
            Task { @MainActor in
                if let item = try? await FileAccess.item(at: target), item.isDirectory { other.navigate(to: target) }
            }
        }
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
            let pane = PaneModel(url: left.url)
            follow(pane)
            right = pane
        }
        isDualPane.toggle()
        if !isDualPane {
            syncsBrowsing = false
            activeSide = .left
        }
    }
}
