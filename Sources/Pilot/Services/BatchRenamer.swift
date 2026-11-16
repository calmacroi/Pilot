import Foundation

/// Settings of a batch rename, as edited in the batch rename sheet.
struct BatchRenameOptions {
    enum Mode: String, CaseIterable, Identifiable {
        case replace = "Replace Text"
        case add = "Add Text"
        case number = "Number Sequence"
        case changeCase = "Change Case"
        var id: String { rawValue }
    }

    enum CaseStyle: String, CaseIterable, Identifiable {
        case lower = "lowercase"
        case upper = "UPPERCASE"
        case title = "Title Case"
        var id: String { rawValue }
    }

    var mode: Mode = .replace
    var find = ""
    var replacement = ""
    var useRegex = false
    var ignoreCase = true
    /// Whether replace and change case also touch the file extension.
    var includeExtension = false
    var addedText = ""
    var addAtEnd = true
    var baseName = "File "
    var startNumber = 1
    var digits = 2
    var caseStyle: CaseStyle = .lower
}

/// Computes and applies batch renames.
enum BatchRenamer {
    /// The new name for each item, in the same order.
    static func newNames(for urls: [URL], options: BatchRenameOptions) -> [String] {
        urls.enumerated().map { index, url in
            let (base, ext) = split(url)
            switch options.mode {
            case .replace:
                guard !options.find.isEmpty else { return url.lastPathComponent }
                if options.includeExtension {
                    return replace(in: url.lastPathComponent, options)
                }
                return join(replace(in: base, options), ext)
            case .add:
                return join(options.addAtEnd ? base + options.addedText : options.addedText + base, ext)
            case .number:
                let number = String(format: "%0\(max(1, options.digits))d", options.startNumber + index)
                return join(options.baseName + number, ext)
            case .changeCase:
                if options.includeExtension {
                    return changeCase(url.lastPathComponent, options.caseStyle)
                }
                return join(changeCase(base, options.caseStyle), ext)
            }
        }
    }

    /// A problem description per item, or nil when the new name is fine.
    static func problems(for urls: [URL], newNames: [String]) -> [String?] {
        let originals = Set(urls.map { $0.path })
        var seen: [String: Int] = [:]
        for (url, name) in zip(urls, newNames) {
            seen[url.deletingLastPathComponent().appendingPathComponent(name).path.lowercased(), default: 0] += 1
        }
        return zip(urls, newNames).map { url, name in
            if name.isEmpty || name == "." || name == ".." { return "Empty name" }
            if name.contains("/") { return "Contains “/”" }
            let target = url.deletingLastPathComponent().appendingPathComponent(name).path
            if seen[target.lowercased(), default: 0] > 1 { return "Duplicate name" }
            if target != url.path, !originals.contains(target),
               FileManager.default.fileExists(atPath: target),
               target.lowercased() != url.path.lowercased() {
                return "Already exists"
            }
            return nil
        }
    }

    /// Renames all items. Goes through temporary names so items can swap names safely.
    static func apply(_ urls: [URL], newNames: [String]) throws {
        let fm = FileManager.default
        var staged: [(temp: URL, final: URL)] = []
        for (url, name) in zip(urls, newNames) where name != url.lastPathComponent {
            let temp = url.deletingLastPathComponent().appendingPathComponent(".pilot-rename-\(UUID().uuidString)")
            try fm.moveItem(at: url, to: temp)
            staged.append((temp, url.deletingLastPathComponent().appendingPathComponent(name)))
        }
        for item in staged {
            try fm.moveItem(at: item.temp, to: item.final)
        }
    }

    private static func split(_ url: URL) -> (String, String) {
        let name = url.lastPathComponent
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]))
            .map { $0.isDirectory == true && $0.isPackage != true } ?? false
        let ext = (name as NSString).pathExtension
        guard !isFolder, !ext.isEmpty else { return (name, "") }
        return ((name as NSString).deletingPathExtension, ext)
    }

    private static func join(_ base: String, _ ext: String) -> String {
        ext.isEmpty ? base : "\(base).\(ext)"
    }

    private static func replace(in text: String, _ options: BatchRenameOptions) -> String {
        if options.useRegex {
            guard let regex = try? NSRegularExpression(
                pattern: options.find, options: options.ignoreCase ? [.caseInsensitive] : []
            ) else { return text }
            let range = NSRange(text.startIndex..., in: text)
            return regex.stringByReplacingMatches(in: text, range: range, withTemplate: options.replacement)
        }
        return text.replacingOccurrences(
            of: options.find, with: options.replacement,
            options: options.ignoreCase ? [.caseInsensitive] : []
        )
    }

    private static func changeCase(_ text: String, _ style: BatchRenameOptions.CaseStyle) -> String {
        switch style {
        case .lower: text.lowercased()
        case .upper: text.uppercased()
        case .title: text.capitalized
        }
    }
}
