import AppKit

/// Opens server files in local apps and uploads them again whenever they are saved.
@MainActor
final class RemoteEditor {
    static let shared = RemoteEditor()

    private struct Session {
        let remote: URL
        let local: URL
        /// State of the local file at the last download or upload.
        var localState: State
        /// Modification date and size on the server at that time, to notice changes by others.
        var remoteState: State
        var isUploading = false
    }

    private struct State: Equatable {
        let modified: Date
        let size: Int64
        init(_ item: TransferItem) { modified = item.modified; size = item.size }
    }

    private var sessions: [URL: Session] = [:]
    private var timer: Timer?

    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Pilot/Remote Files")

    /// Downloads a file to a private folder and returns the copy.
    func download(_ remote: URL, progress: TransferProgress) async throws -> URL {
        let folder = Self.folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let local = folder.child(remote.lastPathComponent)
        let client = try await FileAccess.client(remote)
        guard let info = try await client.attributes(remote.path) else { throw SFTPError.noSuchFile(remote.path) }
        progress.update { $0.totalBytes = info.size; $0.totalFiles = 1; $0.current = remote.lastPathComponent }
        try await client.download(remote.path, to: local) { bytes in progress.update { $0.bytes += Int64(bytes) } }
        return local
    }

    /// Downloads a file, opens it in its default app and keeps the server copy up to date.
    func edit(_ remote: URL, progress: TransferProgress) async throws {
        NSWorkspace.shared.open(try await beginEditing(remote, progress: progress))
    }

    /// Downloads a file and starts watching the copy, which is returned.
    func beginEditing(_ remote: URL, progress: TransferProgress) async throws -> URL {
        if let session = sessions[remote], FileManager.default.fileExists(atPath: session.local.path) { return session.local }
        guard let before = try await Self.remoteItem(remote) else { throw SFTPError.noSuchFile(remote.path) }
        let local = try await download(remote, progress: progress)
        guard let copy = try await FileAccess.item(at: local) else { throw CocoaError(.fileNoSuchFile) }
        sessions[remote] = Session(remote: remote, local: local, localState: State(copy), remoteState: State(before))
        startWatching()
        return local
    }

    /// Looks at the opened files' dates; editors save in too many different ways to watch for events.
    private func startWatching() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in await RemoteEditor.shared.uploadChanges() }
        }
    }

    func uploadChanges() async {
        for session in sessions.values where !session.isUploading {
            guard let current = try? await FileAccess.item(at: session.local), State(current) != session.localState,
                  // Give the editor a moment to finish writing.
                  Date().timeIntervalSince(current.modified) > 0.5 else { continue }
            upload(session, State(current))
        }
    }

    private func upload(_ session: Session, _ state: State) {
        sessions[session.remote]?.isUploading = true
        let remote = session.remote
        TransferQueue.shared.add("Upload changes to “\(remote.lastPathComponent)”", symbol: "arrow.up.circle") { _ in
            // Whatever happened, don't try the same version again; the next save starts over.
            self.sessions[remote]?.localState = state
            self.sessions[remote]?.isUploading = false
        } work: { counters in
            guard let now = try await Self.remoteItem(remote) else {
                throw SFTPError.failure("“\(remote.lastPathComponent)” was deleted on the server. Your version is at \(session.local.path).")
            }
            if State(now) != session.remoteState, !Self.confirmOverwrite(remote) {
                throw SFTPError.failure("Not uploaded, because the file changed on the server. Your version is at \(session.local.path).")
            }
            // Uploading to the link's destination keeps the link itself.
            guard var source = try await FileAccess.item(at: session.local) else { return false }
            source.permissions = now.permissions
            let engine = TransferEngine(isMove: false, progress: counters) { _ in ConflictAnswer(choice: .replace) }
            try await engine.run(pairs: [(source, now.url)])
            if let after = try await Self.remoteItem(remote) { self.sessions[remote]?.remoteState = State(after) }
            return true
        }
    }

    /// The file a URL leads to; `url` of the result is the resolved path.
    private static func remoteItem(_ url: URL) async throws -> TransferItem? {
        let client = try await FileAccess.client(url)
        guard let info = try await client.attributes(url.path) else { return nil }
        guard let login = RemoteConnection(url: url) else { return nil }
        return TransferItem(url: login.url(path: try await client.realPath(url.path)), attributes: info)
    }

    private static func confirmOverwrite(_ url: URL) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(url.lastPathComponent)” was changed on the server"
        alert.informativeText = "Someone else saved this file after you opened it. Uploading your version replaces theirs."
        alert.addButton(withTitle: "Don't Upload")
        alert.addButton(withTitle: "Replace")
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Removes copies from earlier runs. Recent ones stay, in case an upload didn't happen.
    static func removeOldFiles() {
        let limit = Date().addingTimeInterval(-7 * 86_400)
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, date < limit { try? FileManager.default.removeItem(at: url) }
        }
    }
}
