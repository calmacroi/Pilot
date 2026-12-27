import AppKit

/// A Finder color label. Raw values are the numbers Finder stores.
enum FileLabel: Int, CaseIterable, Identifiable {
    case red = 6, orange = 7, yellow = 5, green = 2, blue = 4, purple = 3, gray = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .purple: "Purple"
        case .gray: "Gray"
        }
    }

    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .gray: .systemGray
        }
    }

    /// Round swatch for menus.
    var swatch: NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
    }
}

/// Reads and writes the colors of files the way Finder does, so both apps show the same.
///
/// Finder keeps a file's tags, each a name with an optional color, apart from an older label number;
/// both are written here because other apps read one or the other.
enum FileLabelStore {
    private static let attribute = "com.apple.metadata:_kMDItemUserTags"

    /// The color of the item's last colored tag. `number` is its label number, used if it has no tags.
    static func label(of url: URL, number: Int?) -> FileLabel? {
        guard let tags = tags(of: url) else { return number.flatMap(FileLabel.init(rawValue:)) }
        return label(in: tags)
    }

    static func label(of url: URL) -> FileLabel? {
        label(of: url, number: (try? url.resourceValues(forKeys: [.labelNumberKey]))?.labelNumber)
    }

    /// Gives the item this color or removes it. Tags the user named themselves are kept,
    /// so an item with a colored one keeps that color when its label is removed.
    static func set(_ label: FileLabel?, on url: URL) throws {
        var tags = (tags(of: url) ?? []).filter { !TagNames.all.contains(name(of: $0)) }
        if let label { tags.append("\(TagNames.current[label] ?? label.title)\n\(label.rawValue)") }
        try write(tags, to: url)

        var values = URLResourceValues()
        values.labelNumber = self.label(in: tags)?.rawValue ?? 0
        var target = url
        try target.setResourceValues(values)
    }

    private static func label(in tags: [String]) -> FileLabel? {
        tags.compactMap { tag in
            tag.split(separator: "\n").dropFirst().first.flatMap { Int($0) }.flatMap(FileLabel.init(rawValue:))
        }.last
    }

    private static func name(of tag: String) -> String {
        tag.split(separator: "\n").first.map(String.init) ?? ""
    }

    private static func tags(of url: URL) -> [String]? {
        let size = getxattr(url.path, attribute, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, attribute, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard read == size else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String]
    }

    private static func write(_ tags: [String], to url: URL) throws {
        let result: Int32
        if tags.isEmpty {
            result = removexattr(url.path, attribute, XATTR_NOFOLLOW)
            if result != 0, errno == ENOATTR { return }
        } else {
            let data = try PropertyListSerialization.data(fromPropertyList: tags, format: .binary, options: 0)
            result = data.withUnsafeBytes { setxattr(url.path, attribute, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
        }
        if result != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                NSLocalizedDescriptionKey: "The color of “\(url.lastPathComponent)” can't be changed: \(String(cString: strerror(errno)))",
            ])
        }
    }
}

/// Finder's own names for the color tags, which depend on the system language.
private enum TagNames {
    private static let tables: [String: [String: String]] = {
        let path = "/System/Library/PrivateFrameworks/FinderKit.framework/Versions/A/Resources/LocalizableMerged.loctable"
        guard let table = NSDictionary(contentsOfFile: path) as? [String: Any] else { return [:] }
        return table.compactMapValues { $0 as? [String: Any] }.mapValues { language in
            language.filter { $0.key.hasPrefix("TG_COLOR_") }.compactMapValues { $0 as? String }
        }
    }()

    static let current: [FileLabel: String] = {
        let languages = tables.keys.filter { !(tables[$0] ?? [:]).isEmpty }
        let language = Bundle.preferredLocalizations(from: Array(languages), forPreferences: Locale.preferredLanguages).first ?? "en"
        return Dictionary(uniqueKeysWithValues: FileLabel.allCases.map {
            ($0, tables[language]?["TG_COLOR_\($0.rawValue)"] ?? $0.title)
        })
    }()

    /// The names in every language, to recognize labels set before the language was changed.
    static let all: Set<String> = {
        let known = tables.values.flatMap { names in FileLabel.allCases.compactMap { names["TG_COLOR_\($0.rawValue)"] } }
        return Set(known + FileLabel.allCases.map(\.title))
    }()
}

/// Where a listing shows an item's color.
enum LabelStyle: String, CaseIterable, Identifiable {
    case row, name, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .row: "Whole row"
        case .name: "Name only"
        case .off: "Nowhere"
        }
    }
}

extension Notification.Name {
    /// Colors of files changed; listings on disk need to be read again.
    static let pilotLabelsChanged = Notification.Name("PilotLabelsChanged")
}
