import Foundation

/// Answers the questions `ssh` asks while connecting (password, key passphrase, unknown host key).
///
/// The answers travel through named pipes in a folder only this user can open, so they never
/// appear in process arguments, environment variables or files.
final class AskpassChannel: @unchecked Sendable {
    private let folder: URL
    private let answer: @Sendable (String) -> String?
    private let lock = NSLock()
    private var isClosed = false

    private var promptPipe: String { folder.appendingPathComponent("prompt").path }
    private var replyPipe: String { folder.appendingPathComponent("reply").path }

    /// `answer` runs on a background thread; returning nil declines the question.
    init(answer: @escaping @Sendable (String) -> String?) throws {
        self.answer = answer
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-ask-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard mkfifo(promptPipe, 0o600) == 0, mkfifo(replyPipe, 0o600) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let script = """
        #!/bin/sh
        cd "$(dirname "$0")" || exit 1
        printf '%s' "$1" > prompt || exit 1
        IFS= read -r reply < reply || exit 1
        case "$reply" in
            1*) printf '%s\\n' "${reply#1}" ;;
            *) exit 1 ;;
        esac
        """
        let scriptPath = folder.appendingPathComponent("askpass").path
        guard FileManager.default.createFile(atPath: scriptPath, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        Thread.detachNewThread { [self] in serve() }
    }

    /// Environment that makes `ssh` use this channel.
    var environment: [String: String] {
        ["SSH_ASKPASS": folder.appendingPathComponent("askpass").path, "SSH_ASKPASS_REQUIRE": "force", "DISPLAY": ":0"]
    }

    /// Stops answering and removes the pipes.
    func close() {
        lock.withLock { isClosed = true }
        // Wakes the serving thread, which is blocked waiting for a question.
        let descriptor = open(promptPipe, O_WRONLY | O_NONBLOCK)
        if descriptor >= 0 { Darwin.close(descriptor) }
        try? FileManager.default.removeItem(at: folder)
    }

    private func serve() {
        while !lock.withLock({ isClosed }) {
            guard let input = FileHandle(forReadingAtPath: promptPipe) else { return }
            let prompt = String(decoding: input.readDataToEndOfFile(), as: UTF8.self)
            try? input.close()
            guard !prompt.isEmpty, !lock.withLock({ isClosed }) else { continue }
            send(answer(prompt))
        }
    }

    private func send(_ reply: String?) {
        let line = Data(((reply.map { "1" + $0 } ?? "0") + "\n").utf8)
        // Opening without blocking fails until the script reads, and lets us give up if ssh is gone.
        for _ in 0..<200 where !lock.withLock({ isClosed }) {
            let descriptor = open(replyPipe, O_WRONLY | O_NONBLOCK)
            if descriptor >= 0 {
                _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
                _ = line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
                Darwin.close(descriptor)
                return
            }
            usleep(20_000)
        }
    }
}
