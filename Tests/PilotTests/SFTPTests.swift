import Foundation
import Testing
@testable import Pilot

/// A private OpenSSH server on localhost with its own keys, for testing real connections.
final class TestSSHServer: @unchecked Sendable {
    static let shared = try! TestSSHServer()
    let folder: URL
    let port: Int
    let keyPath: String
    let lockedKeyPath: String
    let passphrase = "test-\(UUID().uuidString)"
    private let process = Process()

    init() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("pilot-sshd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        port = Int.random(in: 20_000...40_000)
        keyPath = folder.appendingPathComponent("key").path
        lockedKeyPath = folder.appendingPathComponent("locked").path
        let host = folder.appendingPathComponent("host").path
        for (path, phrase) in [(keyPath, ""), (lockedKeyPath, passphrase), (host, "")] {
            let keygen = Process()
            keygen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            keygen.arguments = ["-q", "-t", "ed25519", "-N", phrase, "-f", path]
            try keygen.run()
            keygen.waitUntilExit()
        }
        let keys = try String(contentsOfFile: keyPath + ".pub", encoding: .utf8) + String(contentsOfFile: lockedKeyPath + ".pub", encoding: .utf8)
        try keys.write(toFile: folder.appendingPathComponent("authorized").path, atomically: true, encoding: .utf8)
        let config = """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(host)
        PidFile none
        AuthorizedKeysFile \(folder.path)/authorized
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        UsePAM no
        StrictModes no
        PerSourcePenalties no
        Subsystem sftp internal-sftp
        """
        let configPath = folder.appendingPathComponent("config").path
        try config.write(toFile: configPath, atomically: true, encoding: .utf8)
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
        process.arguments = ["-D", "-e", "-f", configPath]
        process.standardError = ProcessInfo.processInfo.environment["PILOT_SSHD_LOG"].flatMap(FileHandle.init(forWritingAtPath:)) ?? .nullDevice
        try process.run()
        atexit { TestSSHServer.shared.stop() }
        // One successful probe only: many would trip the server's flood protection.
        var attempts = 0
        while !isListening, attempts < 100 { usleep(20_000); attempts += 1 }
    }

    func stop() {
        process.terminate()
        try? FileManager.default.removeItem(at: folder)
    }

    private var isListening: Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    /// ssh options that keep tests away from the user's own configuration.
    func options(knownHosts: String = "known", check: String = "accept-new") -> [String] {
        ["-F", "/dev/null", "-o", "UserKnownHostsFile=\(folder.path)/\(knownHosts)", "-o", "StrictHostKeyChecking=\(check)"]
    }

    func connection(key: String? = nil) -> RemoteConnection {
        var connection = RemoteConnection()
        connection.host = "127.0.0.1"
        connection.user = NSUserName()
        connection.port = port
        connection.keyPath = key ?? keyPath
        return connection
    }
}

@MainActor
@Suite(.serialized) struct SFTPTests {
    let server = TestSSHServer.shared
    let sessions = RemoteSessions.shared
    let connection: RemoteConnection
    let remote: URL
    let local: URL
    let fm = FileManager.default

    init() throws {
        let connection = TestSSHServer.shared.connection()
        self.connection = connection
        // First value wins in ssh, so tests put their own host key policy before Pilot's.
        sessions.extraArguments = server.options()
        if !ConnectionStore.shared.connections.contains(where: { $0.key == connection.key }) { ConnectionStore.shared.save(connection) }
        let base = server.folder.appendingPathComponent("t-\(UUID().uuidString)")
        for name in ["remote", "local"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        remote = connection.url(path: base.appendingPathComponent("remote").path)
        local = base.appendingPathComponent("local").normalizedFileURL
    }

    private func onDisk(_ url: URL) -> URL { URL(fileURLWithPath: url.path) }

    private func transfer(_ sources: [URL], to folder: URL, move: Bool = false, choice: ConflictChoice = .stop) async throws -> TransferProgress.Snapshot {
        let progress = TransferProgress()
        _ = try await TransferEngine(isMove: move, progress: progress) { _ in ConflictAnswer(choice: choice, appliesToAll: true) }.run(sources, into: folder)
        return progress.snapshot
    }

    private func randomFile(_ name: String, in folder: URL, bytes: Int) throws -> Data {
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { if bytes > 0 { arc4random_buf($0.baseAddress, bytes) } }
        try data.write(to: folder.appendingPathComponent(name))
        return data
    }

    @Test func listsNamesKindsAndLinks() async throws {
        let disk = onDisk(remote)
        _ = try randomFile("Übersicht & 100% #1?.txt", in: disk, bytes: 12)
        _ = try randomFile(".hidden", in: disk, bytes: 1)
        try fm.createDirectory(at: disk.appendingPathComponent("Ordner"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: disk.path + "/link", withDestinationPath: "Ordner")
        let items = try await sessions.items(in: remote, showHidden: false).sorted { $0.name < $1.name }
        #expect(items.map(\.name) == ["Ordner", "link", "Übersicht & 100% #1?.txt"])
        #expect(items.map(\.isDirectory) == [true, true, false])
        #expect(items[2].size == 12)
        #expect(items[2].url.lastPathComponent == items[2].name)
        #expect(FileItem(url: items[2].url)?.name == items[2].name)
        #expect(try await sessions.items(in: remote, showHidden: true).count == 4)
    }

    @Test(arguments: [0, 1, 32 * 1024, 32 * 1024 + 1, 9_000_000])
    func roundTripKeepsContentAndDate(bytes: Int) async throws {
        let data = try randomFile("file.bin", in: local, bytes: bytes)
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try fm.setAttributes([.modificationDate: date, .posixPermissions: 0o640], ofItemAtPath: local.path + "/file.bin")
        let progress = try await transfer([local.child("file.bin")], to: remote)
        #expect(progress.bytes == Int64(bytes))
        #expect(try Data(contentsOf: onDisk(remote).appendingPathComponent("file.bin")) == data)

        let back = local.appendingPathComponent("back")
        try fm.createDirectory(at: back, withIntermediateDirectories: true)
        _ = try await transfer([remote.child("file.bin")], to: back)
        #expect(try Data(contentsOf: back.appendingPathComponent("file.bin")) == data)
        let attributes = try fm.attributesOfItem(atPath: back.path + "/file.bin")
        #expect(attributes[.modificationDate] as? Date == date)
        #expect((attributes[.posixPermissions] as? Int) == 0o640)
        #expect(try fm.contentsOfDirectory(atPath: remote.path) == ["file.bin"], "no temporary files left")
    }

    private func makeProject() throws -> URL {
        let project = local.appendingPathComponent("Project")
        try fm.createDirectory(at: project.appendingPathComponent("a/b"), withIntermediateDirectories: true)
        try "one".write(to: project.appendingPathComponent("one.txt"), atomically: true, encoding: .utf8)
        try "deep".write(to: project.appendingPathComponent("a/b/deep.txt"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: project.path + "/link", withDestinationPath: "one.txt")
        return project
    }

    @Test func movesFolderToServerAndBack() async throws {
        let project = try makeProject()
        _ = try await transfer([project], to: remote, move: true)
        #expect(!fm.fileExists(atPath: project.path))
        #expect(try String(contentsOfFile: remote.path + "/Project/a/b/deep.txt", encoding: .utf8) == "deep")
        #expect(try fm.destinationOfSymbolicLink(atPath: remote.path + "/Project/link") == "one.txt")

        _ = try await transfer([remote.child("Project")], to: local, move: true)
        #expect(try String(contentsOfFile: local.path + "/Project/a/b/deep.txt", encoding: .utf8) == "deep")
        #expect(!fm.fileExists(atPath: remote.path + "/Project"))
    }

    @Test func skippedFilesAreNeverDeletedByAMove() async throws {
        let project = try makeProject()
        _ = try await transfer([project], to: remote)
        try "changed".write(to: project.appendingPathComponent("one.txt"), atomically: true, encoding: .utf8)
        let progress = TransferProgress()
        let engine = TransferEngine(isMove: true, progress: progress) { ConflictAnswer(choice: $0.isFolderMerge ? .merge : .skip) }
        _ = try await engine.run([project], into: remote)
        #expect(try String(contentsOf: project.appendingPathComponent("one.txt"), encoding: .utf8) == "changed")
        #expect(try String(contentsOfFile: remote.path + "/Project/one.txt", encoding: .utf8) == "one")
    }

    @Test func conflictChoices() async throws {
        let disk = onDisk(remote)
        try "new".write(to: local.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "old".write(to: disk.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let source = local.child("a.txt")
        let read = { try String(contentsOf: disk.appendingPathComponent($0), encoding: .utf8) }

        _ = try await transfer([source], to: remote, choice: .skip)
        #expect(try read("a.txt") == "old")
        _ = try await transfer([source], to: remote, choice: .keepBoth)
        #expect(try read("a.txt") == "old")
        #expect(try read("a 2.txt") == "new")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: disk.path + "/a.txt")
        _ = try await transfer([source], to: remote, choice: .replaceOlder)
        #expect(try read("a.txt") == "old", "a newer file must stay")
        _ = try await transfer([source], to: remote, choice: .replace)
        #expect(try read("a.txt") == "new")
    }

    @Test func managesFilesOnServer() async throws {
        let folder = remote.child("New")
        try await FileAccess.makeDirectory(folder)
        _ = try randomFile("x", in: onDisk(folder), bytes: 3)
        let renamed = try await FileAccess.rename(folder, to: "Renamed")
        #expect(fm.fileExists(atPath: renamed.path + "/x"))
        try await FileAccess.remove(renamed)
        #expect(!fm.fileExists(atPath: renamed.path))
        await #expect(throws: SFTPError.noSuchFile(renamed.path)) { try await FileAccess.client(remote).list(renamed.path) }
    }

    @Test func cancellingLeavesNothingBehind() async throws {
        _ = try randomFile("big.bin", in: local, bytes: 200_000_000)
        let source = local.child("big.bin"), target = remote
        let progress = TransferProgress()
        let task = Task.detached {
            _ = try await TransferEngine(isMove: false, progress: progress) { _ in ConflictAnswer(choice: .stop) }.run([source], into: target)
        }
        while progress.snapshot.bytes == 0 { try await Task.sleep(for: .milliseconds(2)) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(try fm.contentsOfDirectory(atPath: remote.path).isEmpty)
    }

    @Test func syncsBothWaysAndThenFindsNothingToDo() async throws {
        let project = try makeProject()
        try fm.removeItem(atPath: project.path + "/link")
        _ = try randomFile("server.bin", in: onDisk(remote), bytes: 1000)
        var options = SyncOptions()
        options.direction = .both
        let plan = try await FolderSync.plan(left: project, right: remote, options: options)
        #expect(Set(plan.map(\.path)) == ["one.txt", "a", "a/b", "a/b/deep.txt", "server.bin"])
        try await FolderSync.apply(plan, progress: TransferProgress())
        #expect(fm.fileExists(atPath: project.path + "/server.bin"))
        #expect(fm.fileExists(atPath: remote.path + "/a/b/deep.txt"))
        #expect(try await FolderSync.plan(left: project, right: remote, options: options).isEmpty)

        try fm.removeItem(atPath: project.path + "/a/b/deep.txt")
        options.direction = .leftToRight
        #expect(try await FolderSync.plan(left: project, right: remote, options: options).isEmpty, "deleting must be asked for")
        options.deletesExtras = true
        let deletion = try await FolderSync.plan(left: project, right: remote, options: options)
        #expect(deletion.map(\.path) == ["a/b/deep.txt"] && deletion[0].kind == .delete)
        try await FolderSync.apply(deletion, progress: TransferProgress())
        #expect(!fm.fileExists(atPath: remote.path + "/a/b/deep.txt"))
    }

    @Test func asksForHostKeyAndPassphrase() async throws {
        final class Questions: @unchecked Sendable { var all: [SSHQuestion.Kind] = [] }
        let asked = Questions()
        let locked = server.connection(key: server.lockedKeyPath)
        let phrase = server.passphrase
        func connect(trust: String) async throws {
            let channel = try AskpassChannel { prompt in
                let question = SSHQuestion(prompt: prompt)
                asked.all.append(question.kind)
                return question.kind == .trustHost ? trust : phrase
            }
            defer { channel.close() }
            let client = try await SFTPClient.connect(SFTPTransport(
                executable: "/usr/bin/ssh",
                arguments: locked.sshArguments(extra: []).filter { $0 != "--" && $0 != "-s" && $0 != "127.0.0.1" && $0 != "sftp" }
                    + server.options(knownHosts: "ask", check: "ask") + ["-s", "--", "127.0.0.1", "sftp"],
                environment: channel.environment
            ))
            #expect(try await client.realPath("/") == "/")
            client.close()
        }
        await #expect(throws: SFTPError.self) { try await connect(trust: "no") }
        #expect(asked.all == [.trustHost])
        asked.all = []
        try await connect(trust: "yes")
        #expect(asked.all == [.trustHost, .secret])
    }

    @Test func reportsWhyConnectingFailed() async throws {
        var nowhere = connection
        nowhere.port = 1
        do {
            _ = try await sessions.connect(nowhere)
            Issue.record("connected to a closed port")
        } catch {
            #expect(error.localizedDescription.localizedCaseInsensitiveContains("refused"))
        }
        var malicious = RemoteConnection()
        malicious.host = "-oProxyCommand=touch"
        await #expect(throws: SFTPError.self) { try await sessions.connect(malicious) }
    }

    @Test func reconnectsAfterTheConnectionDrops() async throws {
        let first = try await sessions.connect(connection)
        first.close()
        while first.isConnected { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try await sessions.items(in: remote, showHidden: true).isEmpty)
    }

    @Test func searchesBelowFolder() async throws {
        _ = try await transfer([makeProject()], to: remote)
        var found: [String] = []
        for await item in FileSearch.results(for: "*.txt", in: remote, includesHidden: false) { found.append(item.name) }
        #expect(Set(found) == ["one.txt", "deep.txt"])
    }

    private func waitUntil(_ seconds: Double = 5, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func paneBrowsesServer() async throws {
        let disk = onDisk(remote)
        try fm.createDirectory(at: disk.appendingPathComponent("Docs/Deep"), withIntermediateDirectories: true)
        _ = try randomFile("readme.md", in: disk, bytes: 5)
        let browser = BrowserModel(url: local)
        let pane = browser.activePane
        #expect(browser.goTo(path: remote.typedPath, in: pane) == nil)
        try await waitUntil { pane.items.count == 2 }
        #expect(pane.items.map(\.name) == ["Docs", "readme.md"])
        #expect(pane.title == "remote")

        pane.selection = [remote.child("Docs")]
        #expect(pane.previewFolder == remote.child("Docs"))
        _ = pane.listing(of: remote.child("Docs"))
        try await waitUntil { !pane.listing(of: remote.child("Docs")).isEmpty }
        #expect(pane.listing(of: remote.child("Docs")).map(\.name) == ["Deep"])

        browser.open([remote.child("Docs")], in: pane)
        try await waitUntil { pane.items.map(\.name) == ["Deep"] }
        #expect(pane.url == remote.child("Docs"))
        pane.goUp()
        try await waitUntil { pane.items.count == 2 }
        #expect(pane.url == remote && pane.selection == [remote.child("Docs")])

        // Copying to the server through the window's own actions shows up in the pane.
        _ = try randomFile("up.txt", in: local, bytes: 10)
        pane.selection = []
        browser.copy([local.child("up.txt")], to: remote)
        try await waitUntil { pane.items.contains { $0.name == "up.txt" } }
        #expect(fm.fileExists(atPath: disk.path + "/up.txt"))
        #expect(!SidebarStore.shared.recents.contains { $0.path == remote.path }, "server folders aren't local recents")
    }

    @Test func uploadsEditedFile() async throws {
        let disk = onDisk(remote).appendingPathComponent("config.conf")
        try "old".write(to: disk, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o604], ofItemAtPath: disk.path)
        let copy = try await RemoteEditor.shared.beginEditing(remote.child("config.conf"), progress: TransferProgress())
        #expect(try String(contentsOf: copy, encoding: .utf8) == "old")
        await RemoteEditor.shared.uploadChanges()
        #expect(TransferQueue.shared.activeJobs.isEmpty, "nothing changed yet")

        try "new text".write(to: copy, atomically: true, encoding: .utf8)
        try await waitUntil { (try? String(contentsOf: disk, encoding: .utf8)) == "new text" }
        #expect(try String(contentsOf: disk, encoding: .utf8) == "new text")
        #expect(try fm.attributesOfItem(atPath: disk.path)[.posixPermissions] as? Int == 0o604)
        try fm.removeItem(at: copy.deletingLastPathComponent())
    }
}
