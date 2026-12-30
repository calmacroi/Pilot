import AppKit
import SwiftUI

/// Native table of files used by list and column view.
///
/// SwiftUI's own lists ignore clicks on a row's icon and name once rows can be dragged, so
/// selection, dragging and dropping are handled by AppKit here.
struct FileListView: NSViewRepresentable {
    enum Style { case list, column }
    enum Key { case space, enter, left, right, tab }

    let style: Style
    let folder: URL
    let items: [FileItem]
    let selection: Set<URL>
    var sort: [SortCriterion] = []
    var labelStyle = AppSettings.shared.labelStyle
    var tintsFolderIcons = AppSettings.shared.tintsFolderIcons
    /// Lets the owner find the table, e.g. to give it keyboard focus.
    var register: (FileTableView) -> Void = { _ in }
    let onSelect: (Set<URL>) -> Void
    let onOpen: (Set<URL>) -> Void
    var onSort: ([SortCriterion]) -> Void = { _ in }
    let onDrop: (_ urls: [URL], _ target: URL, _ copy: Bool) -> Bool
    let menu: (Set<URL>) -> NSMenu
    let onKey: (Key) -> Bool
    let onActivate: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = FileTableView()
        let coordinator = context.coordinator
        table.coordinator = coordinator
        table.style = .plain
        table.rowHeight = 22
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = style == .list
        table.intercellSpacing = NSSize(width: style == .list ? 10 : 0, height: 0)
        table.columnAutoresizingStyle = style == .list ? .noColumnAutoresizing : .lastColumnOnlyAutoresizingStyle

        for column in style == .list ? FileColumn.allCases : [.name] {
            table.addTableColumn(column.makeTableColumn(isSortable: style == .list))
        }
        if style == .list {
            table.autosaveName = "PilotFileList"
            table.autosaveTableColumns = true
            table.headerView?.menu = coordinator.makeHeaderMenu(for: table)
        } else {
            table.headerView = nil
        }

        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.action = #selector(Coordinator.clicked)
        table.doubleAction = #selector(Coordinator.doubleClicked)
        table.registerForDraggedTypes([.fileURL, .URL])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: false)

        let scroll = FileScrollView()
        scroll.isColumn = style == .column
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = style == .list
        scroll.autohidesScrollers = true
        coordinator.table = table
        coordinator.update(from: nil)
        register(table)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let old = context.coordinator.parent
        context.coordinator.parent = self
        context.coordinator.update(from: old)
        if let table = context.coordinator.table { register(table) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var parent: FileListView
        weak var table: FileTableView?
        /// Set while the table is brought in line with the model, to ignore its own notifications.
        private var isUpdating = false

        init(_ parent: FileListView) { self.parent = parent }

        // MARK: Model to table

        func update(from old: FileListView?) {
            guard let table else { return }
            isUpdating = true
            defer { isUpdating = false }
            if old?.items != parent.items || old?.labelStyle != parent.labelStyle || old?.tintsFolderIcons != parent.tintsFolderIcons {
                table.reloadData()
            }
            if old?.folder != parent.folder, old != nil {
                table.scrollRowToVisible(0)
            }
            let rows = IndexSet(parent.items.indices.filter { parent.selection.contains(parent.items[$0].id) })
            if table.selectedRowIndexes != rows {
                table.selectRowIndexes(rows, byExtendingSelection: false)
                if let first = rows.first { table.scrollRowToVisible(first) }
            }
            let descriptors = parent.sort.map { NSSortDescriptor(key: $0.key.rawValue, ascending: $0.ascending) }
            if parent.style == .list, table.sortDescriptors != descriptors { table.sortDescriptors = descriptors }
        }

        // MARK: Table to model

        private func ids(_ rows: IndexSet) -> Set<URL> {
            Set(rows.filter(parent.items.indices.contains).map { parent.items[$0].id })
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let table else { return }
            parent.onSelect(ids(table.selectedRowIndexes))
        }

        /// Selecting a row again brings its column back to the front even though nothing changed.
        @objc func clicked() {
            guard let table, table.clickedRow >= 0 else { return }
            parent.onSelect(ids(table.selectedRowIndexes))
        }

        @objc func doubleClicked() {
            guard let table, table.clickedRow >= 0 else { return }
            parent.onOpen(ids(table.selectedRowIndexes))
        }

        func handle(_ key: Key) -> Bool { parent.onKey(key) }
        func activate() { parent.onActivate() }

        /// Menu for a right click: on the selection if the row belongs to it, else on that row.
        func menu(forRow row: Int) -> NSMenu {
            guard let table, parent.items.indices.contains(row) else { return parent.menu([]) }
            if !table.selectedRowIndexes.contains(row) {
                table.selectRowIndexes([row], byExtendingSelection: false)
            }
            return parent.menu(ids(table.selectedRowIndexes))
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isUpdating else { return }
            parent.onSort(tableView.sortDescriptors.compactMap { descriptor in
                descriptor.key.flatMap(SortKey.init(rawValue:)).map { SortCriterion($0, ascending: descriptor.ascending) }
            })
        }

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int { parent.items.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = FileColumn(rawValue: tableColumn.identifier.rawValue) else { return nil }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? FileCell
                ?? FileCell(column: column, showsArrow: parent.style == .column)
            cell.show(parent.items[row], labelStyle: parent.labelStyle)
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = LabelRowView()
            view.label = parent.labelStyle == .row ? parent.items[row].label : nil
            return view
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            tableColumn?.identifier.rawValue == FileColumn.name.rawValue ? parent.items[row].name : nil
        }

        // MARK: Drag and drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            let item = parent.items[row]
            return item.url.isRemote ? RemoteFilePromise(item) : item.url as NSURL
        }

        /// Where a drop at this position goes: the folder under the pointer, else the shown folder.
        private func target(row: Int, operation: NSTableView.DropOperation) -> URL {
            guard operation == .on, parent.items.indices.contains(row), parent.items[row].isBrowsable else { return parent.folder }
            return parent.items[row].url
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            let target = target(row: row, operation: operation)
            if target == parent.folder { tableView.setDropRow(-1, dropOperation: .on) }
            let urls = DragPasteboard.urls(from: info.draggingPasteboard)
            guard !urls.isEmpty, !urls.contains(where: { target.isInside($0) }) else { return [] }
            let copies = Self.copies(info)
            // Moving something to where it already is would do nothing.
            if !copies, urls.allSatisfy({ $0.deletingLastPathComponent().normalizedFileURL == target }) { return [] }
            return copies || !DragPasteboard.movesByDefault(urls, to: target) ? .copy : .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation operation: NSTableView.DropOperation) -> Bool {
            parent.onDrop(DragPasteboard.urls(from: info.draggingPasteboard), target(row: row, operation: operation), Self.copies(info))
        }

        /// Holding Option limits the drag to copying.
        private static func copies(_ info: NSDraggingInfo) -> Bool { info.draggingSourceOperationMask == .copy }

        // MARK: Column header menu

        func makeHeaderMenu(for table: NSTableView) -> NSMenu {
            let menu = NSMenu()
            menu.delegate = self
            return menu
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            for column in table?.tableColumns ?? [] where column.identifier.rawValue != FileColumn.name.rawValue {
                let item = ActionMenuItem(column.title) { column.isHidden.toggle() }
                item.state = column.isHidden ? .off : .on
                menu.addItem(item)
            }
        }
    }
}

/// Columns of the list view; raw values match `SortKey` so headers sort by the right attribute.
enum FileColumn: String, CaseIterable {
    case name, dateAdded, dateModified, dateCreated, size, kind, fileType

    var sortKey: SortKey { SortKey(rawValue: rawValue)! }

    func makeTableColumn(isSortable: Bool) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(rawValue))
        column.title = sortKey.title
        column.isHidden = [.dateAdded, .dateCreated, .fileType].contains(self)
        switch self {
        case .name: column.minWidth = isSortable ? 180 : 60; column.width = isSortable ? 320 : 60
        case .dateAdded, .dateModified, .dateCreated: column.minWidth = 90; column.width = 150
        case .size: column.minWidth = 60; column.width = 80
        case .kind: column.minWidth = 80; column.width = 130
        case .fileType: column.minWidth = 50; column.width = 70
        }
        if isSortable {
            column.sortDescriptorPrototype = NSSortDescriptor(key: rawValue, ascending: sortKey.defaultAscending)
        }
        return column
    }

    func text(for item: FileItem) -> String {
        switch self {
        case .name: item.name
        case .dateAdded: Self.text(item.added)
        case .dateModified: Self.text(item.modified)
        case .dateCreated: Self.text(item.created)
        case .size: Self.sizeText(item)
        case .kind: item.kind
        case .fileType: item.fileType.isEmpty ? "--" : item.fileType.uppercased()
        }
    }

    private static func text(_ date: Date) -> String {
        date == .distantPast ? "--" : date.formatted(date: .abbreviated, time: .shortened)
    }

    private static func sizeText(_ item: FileItem) -> String {
        if let size = item.folderSize { return ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
        guard item.isDirectory else { return ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file) }
        return item.isBrowsable && !item.url.isRemote && AppSettings.shared.calculateFolderSizes ? "…" : "--"
    }
}

final class FileTableView: NSTableView {
    weak var coordinator: FileListView.Coordinator?

    override func becomeFirstResponder() -> Bool {
        defer { coordinator?.activate() }
        return super.becomeFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        coordinator?.activate()
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        return coordinator?.menu(forRow: row(at: convert(event.locationInWindow, from: nil)))
    }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        let key: FileListView.Key? = switch event.keyCode {
        case 49: .space
        case 36, 76: .enter
        case 123: .left
        case 124: .right
        case 48: .tab
        default: nil
        }
        if plain, let key, coordinator?.handle(key) == true { return }
        super.keyDown(with: event)
    }
}

/// Passes sideways scrolling in a column on to the row of columns around it.
private final class FileScrollView: NSScrollView {
    /// Set for column view, where the single column always fills the width.
    var isColumn = false

    override func tile() {
        super.tile()
        if isColumn { (documentView as? NSTableView)?.sizeLastColumnToFit() }
    }

    override func scrollWheel(with event: NSEvent) {
        if isColumn, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// Row that shows its item's color over the full width; selected, a stripe of it stays visible.
final class LabelRowView: NSTableRowView {
    var label: FileLabel?

    override var isSelected: Bool {
        didSet { subviews.forEach { ($0 as? FileCell)?.updateColors() } }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard let label else { return }
        label.color.setFill()
        // The gap keeps neighbors of the same color apart.
        NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - 1).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        super.drawSelection(in: dirtyRect)
        guard let label else { return }
        label.color.setFill()
        NSRect(x: 0, y: 0, width: 4, height: bounds.height).fill()
    }
}

private final class FileCell: NSTableCellView {
    private let column: FileColumn
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    /// Color drawn behind the name.
    private var nameLabel: FileLabel?
    private var item: FileItem?
    private let arrow = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Folder")!)

    init(column: FileColumn, showsArrow: Bool) {
        self.column = column
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(column.rawValue)
        label.lineBreakMode = column == .name ? .byTruncatingMiddle : .byTruncatingTail
        label.font = column == .size ? .monospacedDigitSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13)
        label.textColor = column == .name ? .labelColor : .secondaryLabelColor
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField = label

        let stack = NSStackView(views: column == .name ? [icon, label] : [label])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        if column == .name {
            imageView = icon
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
            if showsArrow {
                arrow.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
                arrow.contentTintColor = .secondaryLabelColor
                label.setContentHuggingPriority(.init(1), for: .horizontal)
                stack.addArrangedSubview(arrow)
            }
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: showsArrow ? 6 : 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: showsArrow ? -6 : -2),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        if showsArrow { stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6).isActive = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Image views would keep clicks to themselves; this way they all reach the table.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let nameLabel else { return }
        var rect = convert(label.bounds, from: label)
        rect.size.width = min(rect.width, label.intrinsicContentSize.width)
        nameLabel.color.setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: -4, dy: -1), xRadius: 8, yRadius: 8).fill()
    }

    override func layout() {
        super.layout()
        if nameLabel != nil { needsDisplay = true }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateColors()
    }

    /// Keeps text and icon visible on the color behind them.
    func updateColors() {
        let row = superview as? LabelRowView
        let rowLabel = row?.isSelected == true ? nil : row?.label
        if let behind = column == .name ? nameLabel ?? rowLabel : rowLabel {
            label.textColor = column == .name ? behind.textColor : behind.textColor.withAlphaComponent(0.8)
        } else {
            label.textColor = column == .name ? .labelColor : .secondaryLabelColor
        }
        arrow.contentTintColor = rowLabel?.textColor ?? .secondaryLabelColor
        if let item { icon.image = rowLabel.map { IconCache.iconOnLabel(for: item, $0) } ?? IconCache.icon(for: item) }
    }

    func show(_ item: FileItem, labelStyle: LabelStyle) {
        label.stringValue = column.text(for: item)
        guard column == .name else { return }
        self.item = item
        nameLabel = labelStyle == .name ? item.label : nil
        updateColors()
        needsDisplay = true
        arrow.isHidden = !item.isBrowsable
        alphaValue = item.isHidden ? 0.55 : 1
    }
}

/// Menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}

/// Reads files, on disk or on servers, from a drag or copy.
enum DragPasteboard {
    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []
        for item in pasteboard.pasteboardItems ?? [] {
            guard let raw = item.string(forType: .fileURL) ?? item.string(forType: .URL),
                  let url = URL(string: raw)?.resolvedFileURL.normalizedFileURL, !urls.contains(url) else { continue }
            let isUsable = url.isRemote
                ? RemoteConnection(url: url)?.problem == nil
                : url.isFileURL && !url.path.isEmpty && FileManager.default.fileExists(atPath: url.path)
            if isUsable { urls.append(url) }
        }
        return urls
    }

    /// Like Finder: dragging within a disk (or server) moves, anywhere else copies.
    static func movesByDefault(_ urls: [URL], to folder: URL) -> Bool {
        urls.allSatisfy { url in
            if url.isRemote || folder.isRemote { return url.isRemote && folder.isRemote && url.remoteKey == folder.remoteKey }
            return volume(of: url).map { $0.isEqual(volume(of: folder)) } ?? false
        }
    }

    private static func volume(of url: URL) -> NSObject? {
        (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }
}

/// Drag item for a server file: Pilot reads its address, other apps get the file downloaded.
final class RemoteFilePromise: NSFilePromiseProvider, NSFilePromiseProviderDelegate {
    private let item: FileItem

    init(_ item: FileItem) {
        self.item = item
        super.init()
        fileType = item.isDirectory ? "public.folder" : "public.data"
        delegate = self
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [.URL]
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .URL ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .URL ? item.url.absoluteString : super.pasteboardPropertyList(forType: type)
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { item.name }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        let source = item.url
        Task { @MainActor in
            TransferQueue.shared.add("Copy “\(source.lastPathComponent)” to “\(url.deletingLastPathComponent().displayName)”", symbol: "arrow.down.circle") { state in
                switch state {
                case .failed(let message): completionHandler(SFTPError.failure(message))
                case .stopped: completionHandler(CocoaError(.userCancelled))
                default: completionHandler(nil)
                }
            } work: { counters in
                try await Task.detached {
                    try await TransferEngine(isMove: false, progress: counters) { _ in ConflictAnswer(choice: .keepBoth) }
                        .run(source, exactlyTo: url)
                }.cancellableValue
                return true
            }
        }
    }
}
