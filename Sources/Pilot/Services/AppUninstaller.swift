import Foundation

/// A file an application left in the user's Library.
struct AppLeftover: Identifiable, Hashable {
    let url: URL
    /// True when the name is exactly the app's identifier; false when it only looks related.
    let isCertain: Bool
    var id: URL { url }
}

/// Finds the support files of an application, for removing them together with it.
enum AppUninstaller {
    private static let places = [
        "Application Scripts", "Application Support", "Caches", "Containers", "Cookies", "HTTPStorages",
        "LaunchAgents", "Logs", "Preferences", "Saved Application State", "WebKit",
    ]
    private static let suffixes = ["", ".plist", ".savedState", ".binarycookies"]

    static func leftovers(of app: URL, library: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")) -> [AppLeftover] {
        guard app.pathExtension == "app", let identifier = Bundle(url: app)?.bundleIdentifier, identifier.contains(".") else { return [] }
        let certain = Set(suffixes.map { (identifier + $0).lowercased() })
        let appName = app.deletingPathExtension().lastPathComponent.lowercased()

        var result: [AppLeftover] = []
        for place in places {
            let folder = library.appendingPathComponent(place)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                let candidate = name.lowercased()
                if certain.contains(candidate) {
                    result.append(AppLeftover(url: folder.appendingPathComponent(name), isCertain: true))
                } else if candidate == appName || candidate.hasPrefix(identifier.lowercased() + ".") {
                    // Could belong to another app with the same name or a sibling identifier.
                    result.append(AppLeftover(url: folder.appendingPathComponent(name), isCertain: false))
                }
            }
        }
        return result.sorted { ($0.isCertain ? 0 : 1, $0.url.path) < ($1.isCertain ? 0 : 1, $1.url.path) }
    }
}
