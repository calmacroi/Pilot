import AppKit
import SwiftUI

/// The Drop Stack shelf shown at the bottom of the sidebar.
struct DropStackView: View {
    let browser: BrowserModel
    @State private var isTargeted = false

    var body: some View {
        // Drops are handled by AppKit: SwiftUI's onDrop delivers only one item of a multi-file
        // Finder drag and misses drops over the scrolling list.
        FileDropArea(isTargeted: $isTargeted, onDrop: { urls in
            DropStack.shared.add(urls)
            return true
        }) {
            DropStackContent(browser: browser, isTargeted: isTargeted)
        }
        .onAppear { DropStack.shared.pruneMissing() }
    }
}

private struct DropStackContent: View {
    let browser: BrowserModel
    let isTargeted: Bool
    private let stack = DropStack.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Drop Stack", systemImage: "tray.full")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if !stack.items.isEmpty {
                    Text("\(stack.items.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5)
                        .background(Capsule().fill(.quaternary))
                }
                Spacer()
                Menu {
                    let destination = browser.dropStackDestination.displayName
                    Button("Copy All to “\(destination)”") { browser.emptyDropStack(move: false) }
                    Button("Move All to “\(destination)”") { browser.emptyDropStack(move: true) }
                    Divider()
                    Button("Clear Drop Stack") { stack.clear() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(stack.items.isEmpty)
            }

            if stack.items.isEmpty {
                Text("Drop files here to collect them, then copy or move them all at once.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .multilineTextAlignment(.center)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                            .foregroundStyle(.tertiary)
                    )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(stack.items, id: \.self) { url in
                            row(url)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(stack.items.count) * 20, 120))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isTargeted ? Color.accentColor.opacity(0.15) : Color.clear)
        )
    }

    private func row(_ url: URL) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.icon(for: url))
                .resizable()
                .frame(width: 16, height: 16)
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .frame(height: 18)
        .contentShape(Rectangle())
        .onDrag { NSItemProvider.fileDrag(url) }
        .help(url.path)
        .contextMenu {
            Button("Show in Pilot") {
                browser.activePane.navigate(to: url.deletingLastPathComponent())
                browser.activePane.selection = [url]
            }
            Button("Remove from Drop Stack") { stack.remove(url) }
        }
    }
}

/// AppKit view that accepts file drags and hosts SwiftUI content inside it.
final class FileDropView: NSView {
    /// Receives all dropped file URLs; returns whether the drop was accepted.
    var onDrop: ([URL]) -> Bool = { _ in false }
    /// Called with true while a file drag hovers over the view.
    var onTargetChange: (Bool) -> Void = { _ in }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Every existing file on a drag pasteboard, with Finder's reference URLs turned into paths.
    /// Also reads file URLs sent only as `public.url`, which is all SwiftUI's `.draggable` provides.
    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []
        for item in pasteboard.pasteboardItems ?? [] {
            let raw = item.string(forType: .fileURL) ?? item.string(forType: .URL)
            guard let raw, let url = URL(string: raw)?.resolvedFileURL, url.isFileURL,
                  !url.path.isEmpty, FileManager.default.fileExists(atPath: url.path),
                  !urls.contains(url) else { continue }
            urls.append(url)
        }
        return urls
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepts = !Self.fileURLs(from: sender.draggingPasteboard).isEmpty
        onTargetChange(accepts)
        return accepts ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.fileURLs(from: sender.draggingPasteboard).isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargetChange(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargetChange(false)
        let urls = Self.fileURLs(from: sender.draggingPasteboard)
        return !urls.isEmpty && onDrop(urls)
    }
}

/// Wraps SwiftUI content in a `FileDropView`.
struct FileDropArea<Content: View>: NSViewRepresentable {
    @Binding var isTargeted: Bool
    let onDrop: ([URL]) -> Bool
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> FileDropView {
        let view = FileDropView()
        let host = NSHostingView(rootView: content())
        host.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.topAnchor.constraint(equalTo: view.topAnchor),
            host.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        return view
    }

    func updateNSView(_ view: FileDropView, context: Context) {
        (view.subviews.first as? NSHostingView<Content>)?.rootView = content()
        view.onDrop = onDrop
        let binding = $isTargeted
        view.onTargetChange = { targeted in
            DispatchQueue.main.async { binding.wrappedValue = targeted }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FileDropView, context: Context) -> CGSize? {
        guard let host = nsView.subviews.first else { return nil }
        let width = proposal.width ?? host.fittingSize.width
        return CGSize(width: width, height: host.fittingSize.height)
    }
}
