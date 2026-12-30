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
        icon(for: item.url, folderLabel: item.isBrowsable ? item.label : nil)
    }

    /// A folder's icon in the color of its label if the user wants that.
    static func icon(for url: URL, folderLabel: FileLabel?) -> NSImage {
        guard let label = folderLabel, AppSettings.shared.tintsFolderIcons else { return icon(for: url) }
        let key = "\(label.id):\(url.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let tinted = tint(icon(for: url), with: label.color)
        cache.setObject(tinted, forKey: key)
        return tinted
    }

    /// The folder's icon for a row that is filled with the label's color, on which `icon(for:)` would not show.
    static func iconOnLabel(for item: FileItem, _ label: FileLabel) -> NSImage {
        guard item.isBrowsable, AppSettings.shared.tintsFolderIcons else { return icon(for: item.url) }
        let key = "on \(label.id):\(item.url.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let tinted = tint(icon(for: item.url), with: label.textColor)
        cache.setObject(tinted, forKey: key)
        return tinted
    }

    /// Gives the icon's large areas exactly this color; only what is darker, like the folder's back, stays darker.
    private static func tint(_ image: NSImage, with color: NSColor) -> NSImage {
        let brightness = typicalBrightness(of: image)
        return NSImage(size: image.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            image.draw(in: rect)
            // Shades of gray, brightened until the large areas are white, then multiplied by the color.
            context.setBlendMode(.color)
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(rect)
            context.setBlendMode(.colorDodge)
            context.setFillColor(CGColor(gray: 1 - brightness * 0.9, alpha: 1))
            context.fill(rect)
            context.setBlendMode(.multiply)
            context.setFillColor(color.cgColor)
            context.fill(rect)
            image.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)
            context.endTransparencyLayer()
            return true
        }
    }

    /// Median brightness of the icon's solid pixels, from 0 to 1.
    private static func typicalBrightness(of image: NSImage) -> CGFloat {
        let side = 32
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0.65 }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return 0.65 }
        let values = (0..<side * side).compactMap { index -> CGFloat? in
            let pixel = data + index * 4
            guard pixel[3] > 250 else { return nil }
            return (0.3 * CGFloat(pixel[0]) + 0.59 * CGFloat(pixel[1]) + 0.11 * CGFloat(pixel[2])) / 255
        }.sorted()
        return values.isEmpty ? 0.65 : max(values[values.count / 2], 0.05)
    }

    /// Server files get the icon of their type. Items never listed can only be parent folders.
    private static func remoteIcon(for url: URL) -> NSImage {
        if url.path == "/" { return NSWorkspace.shared.icon(for: .volume) }
        guard let item = RemoteItemCache.shared[url], !item.isDirectory else { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: item.fileType) ?? .data)
    }
}
