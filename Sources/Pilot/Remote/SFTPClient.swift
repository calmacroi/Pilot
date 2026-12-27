import Foundation

enum SFTPError: LocalizedError, Equatable {
    case noSuchFile(String)
    case permissionDenied(String)
    case failure(String)
    case disconnected(String)
    case protocolError(String)

    var errorDescription: String? {
        switch self {
        case .noSuchFile(let path): "“\(path)” doesn't exist on the server."
        case .permissionDenied(let path): "The server denied access to “\(path)”."
        case .failure(let message), .disconnected(let message), .protocolError(let message): message
        }
    }
}

/// Metadata of a file or folder on a server.
struct RemoteAttributes: Equatable, Sendable {
    var size: Int64 = 0
    var permissions: UInt32?
    var modified: Date?

    var isDirectory: Bool { (permissions ?? 0) & 0o170000 == 0o040000 }
    var isSymlink: Bool { (permissions ?? 0) & 0o170000 == 0o120000 }
}

struct RemoteEntry: Sendable {
    let name: String
    var attributes: RemoteAttributes
    /// For symlinks: whether the link leads to a folder.
    var linksToDirectory = false
}

/// The program that carries the SFTP conversation on its standard input and output.
struct SFTPTransport: Sendable {
    var executable: String
    var arguments: [String]
    var environment: [String: String] = [:]
}

/// SFTP version 3 client. Safe to use from several tasks at once; requests run in parallel.
final class SFTPClient: @unchecked Sendable {
    static let chunkSize = 32 * 1024
    private static let parallelChunks = 32
    private static let maxPacketSize = 8 * 1024 * 1024

    private struct Packet {
        let type: UInt8
        var body: ByteReader
    }

    private let process = Process()
    private let toServer = Pipe()
    private let fromServer = Pipe()
    private let errorPipe = Pipe()
    private let writeQueue = DispatchQueue(label: "pilot.sftp.write")
    private let errorsRead = DispatchSemaphore(value: 0)
    private let lock = NSLock()

    private var nextID: UInt32 = 1
    private var pending: [UInt32: CheckedContinuation<Packet, Error>] = [:]
    private var versionContinuation: CheckedContinuation<Packet, Error>?
    private var earlyVersion: Packet?
    private var closeError: SFTPError?
    private var errorOutput = Data()
    private var serverExtensions: Set<String> = []

    /// Called once, on a background thread, when the connection ends for any reason.
    var onClose: (@Sendable () -> Void)?

    /// Starts the transport and completes the SFTP handshake.
    static func connect(_ transport: SFTPTransport) async throws -> SFTPClient {
        let client = SFTPClient()
        try client.start(transport)
        try await withTaskCancellationHandler {
            try await client.handshake()
        } onCancel: {
            client.close()
        }
        return client
    }

    var isConnected: Bool { lock.withLock { closeError == nil } }

    func close() {
        if process.isRunning { process.terminate() }
        writeQueue.async { [toServer] in try? toServer.fileHandleForWriting.close() }
    }

    // MARK: Files and folders

    /// The absolute form of a path; "." is the login folder.
    func realPath(_ path: String) async throws -> String {
        var reply = try await request(16, path: path) { $0.string(path) }
        guard reply.type == 104, try reply.body.uint32() > 0 else { throw unexpected(reply.type) }
        return try reply.body.string()
    }

    /// Contents of a folder without "." and "..".
    func list(_ path: String) async throws -> [RemoteEntry] {
        let handle = try await open(11, path: path) { $0.string(path) }
        var entries: [RemoteEntry] = []
        do {
            while true {
                var reply = try await send(12) { $0.data(handle) }
                if reply.type == 101 {
                    let code = try reply.body.uint32()
                    if code == 1 { break }
                    throw try Self.error(code, &reply.body, path)
                }
                guard reply.type == 104 else { throw unexpected(reply.type) }
                for _ in 0..<(try reply.body.uint32()) {
                    let name = try reply.body.string()
                    _ = try reply.body.string()
                    let attributes = try reply.body.attributes()
                    // A server must not be able to steer writes outside the folder with odd names.
                    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { continue }
                    entries.append(RemoteEntry(name: name, attributes: attributes))
                }
            }
        } catch {
            _ = try? await send(4) { $0.data(handle) }
            throw error
        }
        _ = try? await send(4) { $0.data(handle) }

        let links = entries.indices.filter { entries[$0].attributes.isSymlink }
        try await withThrowingTaskGroup(of: (Int, Bool).self) { group in
            for index in links {
                let target = (path == "/" ? "" : path) + "/" + entries[index].name
                group.addTask { (index, (try? await self.attributes(target))?.isDirectory ?? false) }
            }
            for try await (index, isDirectory) in group { entries[index].linksToDirectory = isDirectory }
        }
        return entries
    }

    /// Attributes of an item, or nil when it doesn't exist.
    func attributes(_ path: String, followLinks: Bool = true) async throws -> RemoteAttributes? {
        do {
            var reply = try await request(followLinks ? 17 : 7, path: path) { $0.string(path) }
            guard reply.type == 105 else { throw unexpected(reply.type) }
            return try reply.body.attributes()
        } catch SFTPError.noSuchFile {
            return nil
        }
    }

    func makeDirectory(_ path: String) async throws {
        _ = try await request(14, path: path) { $0.string(path); $0.uint32(0) }
    }

    func removeFile(_ path: String) async throws {
        _ = try await request(13, path: path) { $0.string(path) }
    }

    /// Removes an empty folder.
    func removeDirectory(_ path: String) async throws {
        _ = try await request(15, path: path) { $0.string(path) }
    }

    /// Renames or moves an item; fails when the target exists.
    func rename(_ path: String, to target: String) async throws {
        if try await attributes(target, followLinks: false) != nil {
            throw SFTPError.failure("“\(target)” already exists on the server.")
        }
        _ = try await request(18, path: path) { $0.string(path); $0.string(target) }
    }

    /// Puts `path` in place of `target` in one step where the server supports it.
    func replace(_ target: String, with path: String) async throws {
        if serverExtensions.contains("posix-rename@openssh.com") {
            _ = try await request(200, path: path) {
                $0.string("posix-rename@openssh.com"); $0.string(path); $0.string(target)
            }
            return
        }
        // Without an atomic replace, keep the old file until the new one is in place.
        let backup = target + ".pilot-old-\(UUID().uuidString.prefix(8))"
        let hadTarget = try await attributes(target, followLinks: false) != nil
        if hadTarget { try await rename(target, to: backup) }
        do {
            try await rename(path, to: target)
        } catch {
            if hadTarget { try? await rename(backup, to: target) }
            throw error
        }
        if hadTarget { try await removeFile(backup) }
    }

    func setAttributes(_ path: String, permissions: UInt32? = nil, modified: Date? = nil) async throws {
        _ = try await request(9, path: path) { $0.string(path); $0.attributes(permissions: permissions, modified: modified) }
    }

    func readLink(_ path: String) async throws -> String {
        var reply = try await request(19, path: path) { $0.string(path) }
        guard reply.type == 104, try reply.body.uint32() > 0 else { throw unexpected(reply.type) }
        return try reply.body.string()
    }

    func makeLink(at path: String, to target: String) async throws {
        // OpenSSH expects the target first, the reverse of the draft; practically all servers follow it.
        _ = try await request(20, path: path) { $0.string(target); $0.string(path) }
    }

    // MARK: Transfers

    /// Downloads a file, overwriting `local`. `progress` receives the number of new bytes.
    func download(_ path: String, to local: URL, progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws {
        guard let info = try await attributes(path) else { throw SFTPError.noSuchFile(path) }
        let handle = try await open(3, path: path) { $0.string(path); $0.uint32(1); $0.uint32(0) }
        do {
            guard FileManager.default.createFile(atPath: local.path, contents: nil) else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: local.path])
            }
            let output = try FileHandle(forWritingTo: local)
            defer { try? output.close() }

            try await withThrowingTaskGroup(of: Void.self) { group in
                var offset: Int64 = 0
                var running = 0
                while offset < info.size {
                    if running == Self.parallelChunks { try await group.next(); running -= 1 }
                    try Task.checkCancellation()
                    let start = offset
                    let length = Int(min(Int64(Self.chunkSize), info.size - offset))
                    group.addTask {
                        var done = 0
                        while done < length {
                            guard let data = try await self.read(handle, at: start + Int64(done), length: length - done, path: path) else {
                                throw SFTPError.failure("“\(path)” changed on the server while it was being downloaded.")
                            }
                            try Self.write(data, to: output.fileDescriptor, at: start + Int64(done))
                            done += data.count
                            progress(data.count)
                        }
                    }
                    running += 1
                    offset += Int64(length)
                }
                try await group.waitForAll()
            }
            // Files such as those in /proc report no size; read whatever is left until the end.
            var tail = info.size
            while let data = try await read(handle, at: tail, length: Self.chunkSize, path: path) {
                try Task.checkCancellation()
                try Self.write(data, to: output.fileDescriptor, at: tail)
                tail += Int64(data.count)
                progress(data.count)
            }
        } catch {
            _ = try? await send(4) { $0.data(handle) }
            throw error
        }
        _ = try await request(4, path: path) { $0.data(handle) }
    }

    /// Uploads a file, overwriting `path`. `progress` receives the number of new bytes.
    func upload(_ local: URL, to path: String, progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws {
        let input = try FileHandle(forReadingFrom: local)
        defer { try? input.close() }
        // write | create | truncate
        let handle = try await open(3, path: path) { $0.string(path); $0.uint32(0x1A); $0.uint32(0) }
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                var offset: UInt64 = 0
                var running = 0
                while let data = try input.read(upToCount: Self.chunkSize), !data.isEmpty {
                    if running == Self.parallelChunks { try await group.next(); running -= 1 }
                    try Task.checkCancellation()
                    let start = offset
                    group.addTask {
                        _ = try await self.request(6, path: path) { $0.data(handle); $0.uint64(start); $0.data(data) }
                        progress(data.count)
                    }
                    running += 1
                    offset += UInt64(data.count)
                }
                try await group.waitForAll()
            }
        } catch {
            _ = try? await send(4) { $0.data(handle) }
            throw error
        }
        _ = try await request(4, path: path) { $0.data(handle) }
    }

    private func read(_ handle: Data, at offset: Int64, length: Int, path: String) async throws -> Data? {
        var reply = try await send(5) { $0.data(handle); $0.uint64(UInt64(offset)); $0.uint32(UInt32(length)) }
        if reply.type == 101 {
            let code = try reply.body.uint32()
            if code == 1 { return nil }
            throw try Self.error(code, &reply.body, path)
        }
        guard reply.type == 103 else { throw unexpected(reply.type) }
        let data = try reply.body.data()
        guard !data.isEmpty, data.count <= length else { throw SFTPError.protocolError("The server sent an invalid data block.") }
        return data
    }

    private static func write(_ data: Data, to descriptor: Int32, at offset: Int64) throws {
        try data.withUnsafeBytes { buffer in
            var done = 0
            while done < buffer.count {
                let count = pwrite(descriptor, buffer.baseAddress! + done, buffer.count - done, offset + Int64(done))
                if count < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                done += count
            }
        }
    }

    // MARK: Requests

    private func open(_ type: UInt8, path: String, build: (inout ByteWriter) -> Void) async throws -> Data {
        var reply = try await request(type, path: path, build: build)
        guard reply.type == 102 else { throw unexpected(reply.type) }
        return try reply.body.data()
    }

    /// Sends a request and turns an error status into a thrown error.
    private func request(_ type: UInt8, path: String, build: (inout ByteWriter) -> Void) async throws -> Packet {
        var reply = try await send(type, build: build)
        if reply.type == 101 {
            let code = try reply.body.uint32()
            if code != 0 { throw try Self.error(code, &reply.body, path) }
        }
        return reply
    }

    private func send(_ type: UInt8, build: (inout ByteWriter) -> Void) async throws -> Packet {
        var body = ByteWriter()
        build(&body)
        return try await withCheckedThrowingContinuation { continuation in
            let id: UInt32? = lock.withLock {
                guard closeError == nil else { return nil }
                let id = nextID
                nextID &+= 1
                pending[id] = continuation
                return id
            }
            guard let id else {
                continuation.resume(throwing: lock.withLock { closeError! })
                return
            }
            var packet = ByteWriter()
            packet.uint32(UInt32(body.bytes.count + 5))
            packet.bytes.append(type)
            packet.uint32(id)
            packet.bytes.append(body.bytes)
            write(packet.bytes)
        }
    }

    private func write(_ data: Data) {
        writeQueue.async { [toServer] in
            // A broken pipe also ends the reading side, which fails every pending request.
            try? toServer.fileHandleForWriting.write(contentsOf: data)
        }
    }

    private static func error(_ code: UInt32, _ body: inout ByteReader, _ path: String) throws -> SFTPError {
        let message = (try? body.string()) ?? ""
        switch code {
        case 2: return .noSuchFile(path)
        case 3: return .permissionDenied(path)
        case 4 where message.isEmpty || message == "Failure":
            return .failure("The server couldn't complete the operation on “\(path)”.")
        case 8: return .failure("The server doesn't support this operation.")
        default: return .failure(message.isEmpty ? "The server reported error \(code) for “\(path)”." : "\(message): \(path)")
        }
    }

    private func unexpected(_ type: UInt8) -> SFTPError {
        .protocolError("The server sent an unexpected reply (\(type)).")
    }

    // MARK: Connection

    private func start(_ transport: SFTPTransport) throws {
        process.executableURL = URL(fileURLWithPath: transport.executable)
        process.arguments = transport.arguments
        process.environment = ProcessInfo.processInfo.environment.merging(transport.environment) { $1 }
        process.standardInput = toServer
        process.standardOutput = fromServer
        process.standardError = errorPipe
        _ = fcntl(toServer.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        Thread.detachNewThread { [self] in readErrors() }
        Thread.detachNewThread { [self] in readReplies() }
    }

    private func handshake() async throws {
        var hello = ByteWriter()
        hello.uint32(5)
        hello.bytes.append(1)
        hello.uint32(3)
        write(hello.bytes)
        var version: Packet = try await withCheckedThrowingContinuation { continuation in
            let ready: Result<Packet, Error>? = lock.withLock {
                if let earlyVersion { return .success(earlyVersion) }
                if let closeError { return .failure(closeError) }
                versionContinuation = continuation
                return nil
            }
            if let ready { continuation.resume(with: ready) }
        }
        let number = try version.body.uint32()
        guard number >= 3 else {
            close()
            throw SFTPError.protocolError("The server only supports SFTP version \(number).")
        }
        while !version.body.isAtEnd {
            serverExtensions.insert(try version.body.string())
            _ = try version.body.data()
        }
    }

    private func readErrors() {
        let descriptor = errorPipe.fileHandleForReading.fileDescriptor
        while let data = Self.read(descriptor, upTo: 4096) {
            lock.withLock { if errorOutput.count < 16_384 { errorOutput.append(data) } }
        }
        errorsRead.signal()
    }

    private func readReplies() {
        let descriptor = fromServer.fileHandleForReading.fileDescriptor
        var problem: String?
        while let header = Self.readExactly(descriptor, 4) {
            var lengthReader = ByteReader(header)
            let length = Int((try? lengthReader.uint32()) ?? 0)
            guard length > 0, length <= Self.maxPacketSize else {
                problem = "The server's reply isn't SFTP. A login script may be printing text."
                break
            }
            guard let payload = Self.readExactly(descriptor, length) else { break }
            deliver(payload)
        }
        finish(problem)
    }

    private func deliver(_ payload: Data) {
        let type = payload[payload.startIndex]
        var body = ByteReader(payload.dropFirst())
        if type == 2 {
            let packet = Packet(type: type, body: body)
            let continuation = lock.withLock {
                let waiting = versionContinuation
                versionContinuation = nil
                if waiting == nil { earlyVersion = packet }
                return waiting
            }
            continuation?.resume(returning: packet)
            return
        }
        guard let id = try? body.uint32() else { return }
        lock.withLock { pending.removeValue(forKey: id) }?.resume(returning: Packet(type: type, body: body))
    }

    private func finish(_ problem: String?) {
        if process.isRunning { process.terminate() }
        _ = errorsRead.wait(timeout: .now() + 1)
        let (waiting, version, error) = lock.withLock {
            let output = String(decoding: errorOutput, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let error = SFTPError.disconnected(problem ?? (output.isEmpty ? "The connection to the server was closed." : output))
            closeError = error
            let result = (Array(pending.values), versionContinuation, error)
            pending.removeAll()
            versionContinuation = nil
            return result
        }
        version?.resume(throwing: error)
        waiting.forEach { $0.resume(throwing: error) }
        onClose?()
    }

    private static func read(_ descriptor: Int32, upTo count: Int) -> Data? {
        var buffer = [UInt8](repeating: 0, count: count)
        while true {
            let received = Darwin.read(descriptor, &buffer, count)
            if received < 0, errno == EINTR { continue }
            return received > 0 ? Data(buffer.prefix(received)) : nil
        }
    }

    private static func readExactly(_ descriptor: Int32, _ count: Int) -> Data? {
        var data = Data(capacity: count)
        while data.count < count {
            guard let part = read(descriptor, upTo: min(count - data.count, 65_536)) else { return nil }
            data.append(part)
        }
        return data
    }
}

/// Builds the body of an SFTP packet.
struct ByteWriter {
    var bytes = Data()

    mutating func uint32(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) } }
    mutating func uint64(_ value: UInt64) { withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) } }
    mutating func data(_ value: Data) { uint32(UInt32(value.count)); bytes.append(value) }
    mutating func string(_ value: String) { data(Data(value.utf8)) }

    mutating func attributes(permissions: UInt32?, modified: Date?) {
        uint32((permissions == nil ? 0 : 4) | (modified == nil ? 0 : 8))
        if let permissions { uint32(permissions & 0o7777) }
        if let modified {
            let seconds = UInt32(clamping: Int64(modified.timeIntervalSince1970))
            uint32(seconds)
            uint32(seconds)
        }
    }
}

/// Reads the body of an SFTP packet, refusing to run past its end.
struct ByteReader {
    private var rest: Data

    init(_ data: Data) { rest = data }

    var isAtEnd: Bool { rest.isEmpty }

    private mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, count <= rest.count else { throw SFTPError.protocolError("The server sent an incomplete reply.") }
        defer { rest = rest.dropFirst(count) }
        return rest.prefix(count)
    }

    mutating func uint32() throws -> UInt32 { try take(4).reduce(0) { $0 << 8 | UInt32($1) } }
    mutating func uint64() throws -> UInt64 { try take(8).reduce(0) { $0 << 8 | UInt64($1) } }
    mutating func data() throws -> Data { Data(try take(Int(try uint32()))) }
    mutating func string() throws -> String { String(decoding: try data(), as: UTF8.self) }

    mutating func attributes() throws -> RemoteAttributes {
        var result = RemoteAttributes()
        let flags = try uint32()
        if flags & 1 != 0 { result.size = Int64(clamping: try uint64()) }
        if flags & 2 != 0 { _ = try uint64() }
        if flags & 4 != 0 { result.permissions = try uint32() }
        if flags & 8 != 0 {
            _ = try uint32()
            result.modified = Date(timeIntervalSince1970: TimeInterval(try uint32()))
        }
        if flags & 0x8000_0000 != 0 {
            for _ in 0..<(try uint32()) { _ = try data(); _ = try data() }
        }
        return result
    }
}
