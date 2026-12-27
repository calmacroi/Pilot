import Foundation
import Testing
@testable import Pilot

@MainActor
@Suite(.serialized) struct ToolTests {
    let folder: URL
    let fm = FileManager.default

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-tools-\(UUID().uuidString)").normalizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ path: String, _ text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test(arguments: ArchiveTool.Format.allCases)
    func archivesRoundTrip(format: ArchiveTool.Format) async throws {
        _ = try write("Ordner/Übung.txt", "eins")
        let other = try write("-n dash.txt", "zwei")
        let archive = try await ArchiveTool.compress([folder.appendingPathComponent("Ordner"), other], format: format)
        #expect(archive.lastPathComponent == "Archive.\(format.rawValue)")
        #expect(ArchiveTool.isArchive(archive))
        let result = try await ArchiveTool.extract(archive)
        #expect(result.lastPathComponent == "Archive")
        #expect(try String(contentsOf: result.appendingPathComponent("Ordner/Übung.txt"), encoding: .utf8) == "eins")
        #expect(try String(contentsOf: result.appendingPathComponent("-n dash.txt"), encoding: .utf8) == "zwei")
        #expect(try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".pilot") }.isEmpty)
    }

    @Test func brokenArchiveReportsAndCleansUp() async throws {
        let archive = try write("broken.zip", "not a zip")
        await #expect(throws: SFTPError.self) { try await ArchiveTool.extract(archive) }
        #expect(try fm.contentsOfDirectory(atPath: folder.path) == ["broken.zip"])
    }

    @Test func archivesCannotWriteOutsideTheirFolder() async throws {
        let archive = folder.appendingPathComponent("evil.zip")
        let script = "import zipfile,sys\nz=zipfile.ZipFile(sys.argv[1],'w')\nz.writestr('../escaped.txt','x')\nz.writestr('ok.txt','x')"
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", "-c", script, archive.path]
        try python.run()
        python.waitUntilExit()
        _ = try? await ArchiveTool.extract(archive)
        #expect(!fm.fileExists(atPath: folder.path + "/escaped.txt"))
    }

    @Test func leftoversSeparateCertainFromSimilar() throws {
        let app = folder.appendingPathComponent("Demo.app")
        let info: NSDictionary = ["CFBundleIdentifier": "org.example.demo", "CFBundleExecutable": "Demo"]
        try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        for path in ["Preferences/org.example.demo.plist", "Caches/org.example.demo/x", "Application Support/Demo/x",
                     "Preferences/org.example.demo.other.plist", "Preferences/org.example.demonstration.plist", "Caches/com.unrelated/x"] {
            _ = try write("Library/" + path)
        }
        let found = AppUninstaller.leftovers(of: app, library: folder.appendingPathComponent("Library"))
        #expect(Set(found.filter(\.isCertain).map(\.url.lastPathComponent)) == ["org.example.demo.plist", "org.example.demo"])
        #expect(Set(found.filter { !$0.isCertain }.map(\.url.lastPathComponent)) == ["Demo", "org.example.demo.other.plist"])
    }

    @Test func typedAddresses() throws {
        #expect(URL(typedAddress: "sftp://me@Example.com:2222/a b/ü#1/")?.path == "/a b/ü#1")
        #expect(URL(typedAddress: "sftp://me@Example.com:2222/a")?.remoteKey == "me@example.com:2222")
        #expect(URL(typedAddress: "sftp://example.com")?.path == "/")
        #expect(URL(typedAddress: "sftp://-oProxyCommand=x/") == nil)
        #expect(URL(typedAddress: "/local") == nil)
        let url = try #require(URL(typedAddress: "sftp://h/x/../y/./z"))
        #expect(url.path == "/y/z" && url.deletingLastPathComponent().normalizedFileURL.path == "/y")
        #expect(url.child("100%.txt").lastPathComponent == "100%.txt")
        #expect(!url.isInside(URL(fileURLWithPath: "/")))
    }

    @Test func readsHostsFromSSHConfig() throws {
        let config = try write("config", "Host alpha beta *.example.com\n  HostName 1.2.3.4\nhost gamma\n# Host no\nHost *\n")
        #expect(ConnectionStore.sshConfigHosts(at: config.path) == ["alpha", "beta", "gamma"])
    }

    @Test func quickOpenRanksTitlesFirst() {
        let entries = ["Downloads", "Sync Panes", "Documents", "Old Docs"].map {
            QuickOpenSheet.Entry(title: $0, detail: "/x/\($0)", symbol: "folder") {}
        }
        #expect(QuickOpenSheet.matches(entries, "doc").map(\.title) == ["Documents", "Old Docs"])
        #expect(QuickOpenSheet.matches(entries, "dl").map(\.title) == ["Downloads"])
        #expect(QuickOpenSheet.matches(entries, "").count == 4)
    }

    @Test func syncBrowsingFollowsIntoAndOutOfFolders() async throws {
        for side in ["L", "R"] { _ = try write("\(side)/sub/deep/x") }
        let tab = TabModel(url: folder.appendingPathComponent("L"))
        tab.toggleDualPane()
        let right = try #require(tab.right)
        right.navigate(to: folder.appendingPathComponent("R"))
        tab.syncsBrowsing = true
        tab.left.navigate(to: folder.appendingPathComponent("L/sub/deep"))
        for _ in 0..<50 where right.url.lastPathComponent != "deep" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(right.url == folder.appendingPathComponent("R/sub/deep").normalizedFileURL)
        right.goUp()
        #expect(tab.left.url == folder.appendingPathComponent("L/sub").normalizedFileURL)
    }

    @Test func localConflictsNeverLoseData() async throws {
        let source = try write("in/a.txt", "new")
        let target = try write("out/a.txt", "old")
        for (choice, first, second) in [(ConflictChoice.skip, "old", nil), (.keepBoth, "old", "new")] as [(ConflictChoice, String, String?)] {
            _ = try await TransferEngine(isMove: false, progress: TransferProgress()) { _ in ConflictAnswer(choice: choice) }
                .run([source], into: folder.appendingPathComponent("out"))
            #expect(try String(contentsOf: target, encoding: .utf8) == first)
            #expect((try? String(contentsOf: folder.appendingPathComponent("out/a 2.txt"), encoding: .utf8)) == second)
        }
        await #expect(throws: FileOperationError.self) {
            try await TransferEngine(isMove: false, progress: TransferProgress()) { _ in ConflictAnswer(choice: .stop) }
                .run([folder.appendingPathComponent("in")], into: folder.appendingPathComponent("in"))
        }
    }

    @Test func syncNeverOverwritesNewerFilesUnasked() async throws {
        let left = try write("L/a.txt", "older"), right = try write("R/a.txt", "newer!")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-500)], ofItemAtPath: left.path)
        var options = SyncOptions()
        let folders = (left.deletingLastPathComponent().normalizedFileURL, right.deletingLastPathComponent().normalizedFileURL)
        let oneWay = try await FolderSync.plan(left: folders.0, right: folders.1, options: options)
        #expect(oneWay.count == 1 && oneWay[0].replacesNewer && !oneWay[0].isEnabled)
        options.direction = .both
        let both = try await FolderSync.plan(left: folders.0, right: folders.1, options: options)
        #expect(both.count == 1 && !both[0].changesRight && both[0].isEnabled)
    }
}
