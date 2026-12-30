import QuickLookThumbnailing
import SwiftUI

/// Info panel for the active pane's selection, or its folder when nothing is selected.
struct InspectorView: View {
    let browser: BrowserModel

    var body: some View {
        let pane = browser.activePane
        let urls = pane.selectedURLs
        Group {
            if urls.count > 1 {
                MultipleSelectionInfo(items: pane.selectedItems)
            } else if pane.url.isRemote {
                RemoteInspector(url: urls.first ?? pane.url, browser: browser)
            } else {
                ItemInspector(url: urls.first ?? pane.url, browser: browser)
                    .id(urls.first ?? pane.url)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Details of a server item as far as the folder listing contains them.
private struct RemoteInspector: View {
    let url: URL
    let browser: BrowserModel

    var body: some View {
        let item = RemoteItemCache.shared[url]
        VStack(alignment: .leading, spacing: 14) {
            Image(nsImage: IconCache.icon(for: url))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 96)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.displayName).font(.headline).textSelection(.enabled)
                Text(item?.kind ?? "Folder").foregroundStyle(.secondary)
            }
            if let item {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow { Text("Size").foregroundStyle(.secondary); Text(FileColumn.size.text(for: item)) }
                    GridRow { Text("Modified").foregroundStyle(.secondary); Text(FileColumn.dateModified.text(for: item)) }
                    if let mode = item.permissions {
                        GridRow { Text("Mode").foregroundStyle(.secondary); Text(String(mode & 0o7777, radix: 8)).monospaced() }
                    }
                }
                .font(.callout)
            }
            Text(url.typedPath)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
            Button("Copy POSIX Path") { browser.copyPaths([url]) }.controlSize(.small)
        }
        .padding(14)
    }
}

/// Color swatches; the first one removes the color, the last one chooses a new one.
private struct LabelPicker: View {
    let selected: FileLabel?
    let onPick: (FileLabel?) -> Void
    let onChoose: () -> Void
    @Environment(AppSettings.self) private var settings

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 18, maximum: 18), spacing: 6)], alignment: .leading, spacing: 6) {
            Button { onPick(nil) } label: { Image(systemName: "xmark.circle").frame(width: 18, height: 18) }
                .help("None")
                .accessibilityLabel("No color")
            ForEach(settings.labels(including: [selected].compactMap { $0 })) { label in
                Button { onPick(label) } label: {
                    Circle().fill(Color(nsColor: label.color))
                        .overlay { Circle().strokeBorder(.primary.opacity(0.2)) }
                        .frame(width: 14, height: 14)
                        .padding(2)
                        .overlay { if label == selected { Circle().strokeBorder(.primary, lineWidth: 1.5) } }
                }
                .help(label.title)
                .accessibilityLabel(label.title)
                .accessibilityAddTraits(label == selected ? .isSelected : [])
                .contextMenu {
                    if settings.customLabels.contains(label) {
                        Button("Remove from Colors") { settings.customLabels.removeAll { $0 == label } }
                    }
                }
            }
            Button(action: onChoose) { Image(systemName: "plus.circle").frame(width: 18, height: 18) }
                .help("Other Color…")
                .accessibilityLabel("Other color")
        }
        .buttonStyle(.plain)
    }
}

private struct ItemInspector: View {
    let url: URL
    let browser: BrowserModel

    @State private var thumbnail: NSImage?
    @State private var folderSize: Int64?
    @State private var info = ItemInfo()
    @State private var label: FileLabel?
    @Environment(AppSettings.self) private var settings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(nsImage: tintedFolder ?? thumbnail ?? IconCache.icon(for: url))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .shadow(color: .black.opacity(thumbnail == nil ? 0 : 0.2), radius: 3, y: 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(url.displayName).font(.headline).textSelection(.enabled)
                    Text(info.kind).foregroundStyle(.secondary)
                }

                section("General") {
                    row("Size", sizeText)
                    row("Created", info.created.map(Self.format) ?? "--")
                    row("Modified", info.modified.map(Self.format) ?? "--")
                    if let opened = info.lastOpened { row("Opened", Self.format(opened)) }
                }

                section("Color") {
                    LabelPicker(selected: label) { browser.setLabel($0, on: [url]) } onChoose: { browser.chooseColor(for: [url]) }
                }

                section("Where") {
                    Text(url.path)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Copy POSIX Path") { browser.copyPaths([url]) }
                        .controlSize(.small)
                }

                section("Permissions") {
                    row("Owner", info.owner)
                    row("Group", info.group)
                    row("Mode", info.permissions)
                }

                HStack {
                    Button("Open") { NSWorkspace.shared.open(url) }
                    Button("Show in Finder") { browser.revealInFinder([url]) }
                }
                .controlSize(.small)
            }
            .padding(14)
        }
        .onAppear { label = FileLabelStore.label(of: url) }
        .onReceive(NotificationCenter.default.publisher(for: .pilotLabelsChanged)) { _ in label = FileLabelStore.label(of: url) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in label = FileLabelStore.label(of: url) }
        .task(id: url) {
            info = ItemInfo(url: url)
            if info.isFolder {
                FolderSizeService.shared.size(of: url) { folderSize = $0 }
            }
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 180, height: 180), scale: 2, representationTypes: .thumbnail
            )
            thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }

    private var tintedFolder: NSImage? {
        guard info.isFolder, let label, settings.tintsFolderIcons else { return nil }
        return IconCache.icon(for: url, folderLabel: label)
    }

    private var sizeText: String {
        if info.isFolder {
            guard let folderSize else { return "Calculating…" }
            return "\(ByteCountFormatter.string(fromByteCount: folderSize, countStyle: .file)) on disk"
        }
        return "\(ByteCountFormatter.string(fromByteCount: info.size, countStyle: .file)) (\(info.size.formatted()) bytes)"
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            Text(value).textSelection(.enabled)
        }
        .font(.callout)
    }

    private static func format(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct ItemInfo {
    var kind = ""
    var isFolder = false
    var size: Int64 = 0
    var created: Date?
    var modified: Date?
    var lastOpened: Date?
    var owner = "--"
    var group = "--"
    var permissions = "--"

    init() {}

    init(url: URL) {
        let values = try? url.resourceValues(forKeys: [
            .localizedTypeDescriptionKey, .isDirectoryKey, .isPackageKey, .fileSizeKey,
            .creationDateKey, .contentModificationDateKey, .contentAccessDateKey,
        ])
        kind = values?.localizedTypeDescription ?? ""
        isFolder = values?.isDirectory == true
        size = Int64(values?.fileSize ?? 0)
        created = values?.creationDate
        modified = values?.contentModificationDate
        lastOpened = values?.contentAccessDate

        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) {
            owner = attributes[.ownerAccountName] as? String ?? "--"
            group = attributes[.groupOwnerAccountName] as? String ?? "--"
            if let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue {
                permissions = "\(Self.symbolic(mode, isFolder: isFolder))  (\(String(mode, radix: 8)))"
            }
        }
    }

    private static func symbolic(_ mode: Int, isFolder: Bool) -> String {
        let flags = ["r", "w", "x"]
        let bits = (0..<9).map { index in
            mode & (1 << (8 - index)) != 0 ? flags[index % 3] : "-"
        }
        return (isFolder ? "d" : "-") + bits.joined()
    }
}

private struct MultipleSelectionInfo: View {
    let items: [FileItem]

    var body: some View {
        let files = items.filter { !$0.isDirectory }
        let folders = items.count - files.count
        let total = files.reduce(Int64(0)) { $0 + $1.size } + items.compactMap(\.folderSize).reduce(0, +)

        VStack(spacing: 10) {
            ZStack {
                ForEach(Array(items.prefix(3).enumerated()), id: \.offset) { index, item in
                    Image(nsImage: IconCache.icon(for: item.url))
                        .resizable()
                        .frame(width: 96, height: 96)
                        .offset(x: CGFloat(index) * 14, y: CGFloat(index) * -8)
                }
            }
            .frame(height: 130)
            Text("\(items.count) items").font(.headline)
            Text("\(files.count) files, \(folders) folders").foregroundStyle(.secondary)
            Text(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
            if folders > 0, items.contains(where: { $0.isDirectory && $0.folderSize == nil }) {
                Text("Turn on View ▸ Calculate Folder Sizes to include folder contents.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
    }
}
