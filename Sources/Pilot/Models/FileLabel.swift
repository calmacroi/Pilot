import AppKit

/// A color label: one of Finder's seven, or a color the user chose.
struct FileLabel: Hashable, Identifiable {
    /// Finder's number of the color; for a chosen color, of the one that comes closest.
    let number: Int
    /// The chosen color as `#RRGGBB`; nil for Finder's own.
    let hex: String?

    static let red = FileLabel(standard: 6), orange = FileLabel(standard: 7), yellow = FileLabel(standard: 5)
    static let green = FileLabel(standard: 2), blue = FileLabel(standard: 4), purple = FileLabel(standard: 3)
    static let gray = FileLabel(standard: 1)

    /// Finder's colors, in its order.
    static let standard = [red, orange, yellow, green, blue, purple, gray]

    private init(standard number: Int) {
        self.number = number
        hex = nil
    }

    init?(number: Int) {
        guard (1...7).contains(number) else { return nil }
        self.init(standard: number)
    }

    /// A color written as `#RRGGBB`.
    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), hex.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        self.hex = hex.uppercased()
        number = Self.closestNumber(to: Self.color(hex: hex))
    }

    init?(color: NSColor) {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        self.init(hex: String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2]))
    }

    var id: String { hex ?? String(number) }
    var isCustom: Bool { hex != nil }

    var title: String {
        if let hex { return hex }
        return switch number {
        case 6: "Red"
        case 7: "Orange"
        case 5: "Yellow"
        case 2: "Green"
        case 4: "Blue"
        case 3: "Purple"
        default: "Gray"
        }
    }

    var color: NSColor {
        if let hex { return Self.color(hex: hex) }
        return switch number {
        case 6: .systemRed
        case 7: .systemOrange
        case 5: .systemYellow
        case 2: .systemGreen
        case 4: .systemBlue
        case 3: .systemPurple
        default: .systemGray
        }
    }

    /// Black or white, whichever is readable on the color.
    var textColor: NSColor {
        let color = color
        return NSColor(name: nil) { appearance in
            var luminance: CGFloat = 0
            appearance.performAsCurrentDrawingAppearance {
                guard let color = color.usingColorSpace(.sRGB) else { return }
                func linear(_ value: CGFloat) -> CGFloat { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
                luminance = 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
            }
            return luminance > 0.25 ? .black : .white
        }
    }

    private static func color(hex: String) -> NSColor {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func closestNumber(to color: NSColor) -> Int {
        guard color.saturationComponent > 0.15, color.brightnessComponent > 0.15 else { return gray.number }
        let hues: [(label: FileLabel, degrees: CGFloat)] = [(red, 0), (orange, 30), (yellow, 52), (green, 130), (blue, 212), (purple, 285)]
        func distance(_ degrees: CGFloat) -> CGFloat {
            let difference = abs(color.hueComponent * 360 - degrees)
            return min(difference, 360 - difference)
        }
        return hues.min { distance($0.degrees) < distance($1.degrees) }?.label.number ?? gray.number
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
/// both are written here because other apps read one or the other. A chosen color becomes a tag named
/// after its value, with the closest color Finder has.
enum FileLabelStore {
    private static let attribute = "com.apple.metadata:_kMDItemUserTags"

    /// The color of the item's last colored tag. `number` is its label number, used if it has no tags.
    static func label(of url: URL, number: Int?) -> FileLabel? {
        guard let tags = tags(of: url) else { return number.flatMap(FileLabel.init(number:)) }
        return label(in: tags)
    }

    static func label(of url: URL) -> FileLabel? {
        label(of: url, number: (try? url.resourceValues(forKeys: [.labelNumberKey]))?.labelNumber)
    }

    /// Gives the item this color or removes it. Tags the user named themselves are kept,
    /// so an item with a colored one keeps that color when its label is removed.
    static func set(_ label: FileLabel?, on url: URL) throws {
        var tags = (tags(of: url) ?? []).filter { !TagNames.all.contains(name(of: $0)) && FileLabel(hex: name(of: $0)) == nil }
        if let label { tags.append("\(TagNames.current[label] ?? label.title)\n\(label.number)") }
        try write(tags, to: url)

        var values = URLResourceValues()
        values.labelNumber = self.label(in: tags)?.number ?? 0
        var target = url
        try target.setResourceValues(values)
    }

    private static func label(in tags: [String]) -> FileLabel? {
        tags.compactMap { tag in
            tag.split(separator: "\n").dropFirst().first.flatMap { Int($0) }.flatMap { FileLabel(hex: name(of: tag)) ?? FileLabel(number: $0) }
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
        return Dictionary(uniqueKeysWithValues: FileLabel.standard.map {
            ($0, tables[language]?["TG_COLOR_\($0.number)"] ?? $0.title)
        })
    }()

    /// The names in every language, to recognize labels set before the language was changed.
    static let all: Set<String> = {
        let known = tables.values.flatMap { names in FileLabel.standard.compactMap { names["TG_COLOR_\($0.number)"] } }
        return Set(known + FileLabel.standard.map(\.title))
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
