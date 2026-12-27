import AppKit
import UniformTypeIdentifiers

/// Finder icons for files, cached because fetching them is comparatively expensive.
enum IconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 2000
        return cache
    }()

    static func icon(for url: URL) -> NSImage {
        if url.isRemote { return remoteIcon(for: url) }
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: key)
        return icon
    }

    /// The item's icon, in its label color for folders if the user wants that.
    static func icon(for item: FileItem) -> NSImage {
        guard let label = item.label, item.isBrowsable, AppSettings.shared.tintsFolderIcons else { return icon(for: item.url) }
        let key = "\(label.rawValue):\(item.url.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let tinted = tint(icon(for: item.url), with: label.color)
        cache.setObject(tinted, forKey: key)
        return tinted
    }

    /// Replaces hue and saturation but keeps the shading, so the icon stays recognizable.
    private static func tint(_ image: NSImage, with color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            image.draw(in: rect)
            context.setBlendMode(.color)
            context.setFillColor(color.cgColor)
            context.fill(rect)
            image.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)
            context.endTransparencyLayer()
            return true
        }
    }

    /// Server files get the icon of their type. Items never listed can only be parent folders.
    private static func remoteIcon(for url: URL) -> NSImage {
        if url.path == "/" { return NSWorkspace.shared.icon(for: .volume) }
        guard let item = RemoteItemCache.shared[url], !item.isDirectory else { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: item.fileType) ?? .data)
    }
}
