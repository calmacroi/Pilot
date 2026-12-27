import AppKit
import Observation

/// Open server connections, created on demand and shared by all windows.
@MainActor
@Observable
final class RemoteSessions {
    static let shared = RemoteSessions()

    enum Status: Equatable { case connecting, connected }

    /// Current state per connection key; disconnected servers are absent.
    private(set) var status: [String: Status] = [:]

    @ObservationIgnored private var clients: [String: SFTPClient] = [:]
    @ObservationIgnored private var connecting: [String: Task<SFTPClient, Error>] = [:]
    /// Passwords typed for this run of the app but not saved.
    @ObservationIgnored private var typedSecrets: [String: String] = [:]

    /// Logins used in this run, so unsaved ones can reconnect with the same key.
    @ObservationIgnored private var logins: [String: RemoteConnection] = [:]

    /// Asks the user a question from ssh; replaceable for tests.
    @ObservationIgnored var askUser: @Sendable (SSHQuestion, RemoteConnection) -> String? = { question, connection in
        DispatchQueue.main.sync { MainActor.assumeIsolated { SSHQuestionAlert.run(question, for: connection) } }
    }
    /// Extra ssh options, for tests.
    @ObservationIgnored var extraArguments: [String] = []

    /// Uses `secret` as the password for the next connections to this server.
    func remember(_ secret: String, for connection: RemoteConnection) {
        typedSecrets[connection.key] = secret
    }

    /// The session for a remote URL, connecting first if necessary.
    func client(for url: URL) async throws -> SFTPClient {
        guard let login = RemoteConnection(url: url) else {
            throw SFTPError.failure("“\(url.absoluteString)” isn't a server address.")
        }
        let saved = ConnectionStore.shared.connections.first { $0.key == login.key }
        return try await connect(saved ?? logins[login.key] ?? login)
    }

    func connect(_ connection: RemoteConnection) async throws -> SFTPClient {
        let key = connection.key
        if let client = clients[key], client.isConnected { return client }
        if let running = connecting[key] { return try await running.value }
        if let problem = connection.problem { throw SFTPError.failure(problem) }

        logins[key] = connection
        let secret = typedSecrets[key] ?? RemoteKeychain.secret(for: key)
        let ask = askUser
        let extra = extraArguments
        let task = Task.detached { () -> SFTPClient in
            let answers = AnswerOnce(secret)
            let channel = try AskpassChannel { prompt in
                let question = SSHQuestion(prompt: prompt)
                if question.kind == .secret, let known = answers.take() { return known }
                return ask(question, connection)
            }
            defer { channel.close() }
            return try await SFTPClient.connect(SFTPTransport(
                executable: "/usr/bin/ssh",
                arguments: connection.sshArguments(extra: extra),
                environment: channel.environment
            ))
        }
        connecting[key] = task
        status[key] = .connecting
        defer { connecting[key] = nil }
        do {
            let client = try await task.value
            clients[key] = client
            status[key] = .connected
            client.onClose = { [weak self, weak client] in
                Task { @MainActor in
                    guard let self, let client, self.clients[key] === client else { return }
                    self.clients[key] = nil
                    self.status[key] = nil
                }
            }
            return client
        } catch {
            status[key] = nil
            throw error
        }
    }

    func disconnect(_ key: String) {
        connecting[key]?.cancel()
        clients.removeValue(forKey: key)?.close()
        typedSecrets[key] = nil
        status[key] = nil
        RemoteItemCache.shared.removeAll(forKey: key)
    }

    func disconnectAll() {
        clients.values.forEach { $0.close() }
        clients = [:]
        status = [:]
    }

    /// Offers a known password a single time, so a wrong one leads to a question, not a loop.
    private final class AnswerOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        init(_ value: String?) { self.value = value }
        func take() -> String? { lock.withLock { defer { value = nil }; return value } }
    }
}

/// Something ssh wants to know before it can connect.
struct SSHQuestion: Sendable {
    enum Kind { case secret, trustHost, other }
    let prompt: String

    var kind: Kind {
        let text = prompt.lowercased()
        if text.contains("(yes/no") { return .trustHost }
        if text.contains("password") || text.contains("passphrase") { return .secret }
        return .other
    }
}

/// Shows an ssh question to the user.
@MainActor
enum SSHQuestionAlert {
    static func run(_ question: SSHQuestion, for connection: RemoteConnection) -> String? {
        let alert = NSAlert()
        if question.kind == .trustHost {
            alert.alertStyle = .warning
            alert.messageText = "Pilot hasn't connected to “\(connection.title)” before"
            alert.informativeText = question.prompt
                .replacingOccurrences(of: "Are you sure you want to continue connecting (yes/no/[fingerprint])?", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                + "\n\nOnly trust the server if this fingerprint matches the one its administrator gave you."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Trust and Connect")
            return alert.runModal() == .alertSecondButtonReturn ? "yes" : "no"
        }

        alert.messageText = "Connect to “\(connection.title)”"
        alert.informativeText = question.prompt
        let field = question.kind == .secret ? NSSecureTextField() : NSTextField()
        field.frame = NSRect(x: 0, y: 28, width: 280, height: 24)
        let save = NSButton(checkboxWithTitle: "Save in keychain", target: nil, action: nil)
        save.frame = NSRect(x: 0, y: 0, width: 280, height: 20)
        save.isHidden = question.kind != .secret
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 56))
        box.addSubview(field)
        box.addSubview(save)
        alert.accessoryView = box
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        if question.kind == .secret {
            RemoteSessions.shared.remember(field.stringValue, for: connection)
            if save.state == .on { RemoteKeychain.setSecret(field.stringValue, for: connection.key) }
        }
        return field.stringValue
    }
}
