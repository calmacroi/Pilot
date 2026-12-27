import Foundation
import Observation
import Security

/// A server the user can connect to. `user` and `port` may be left out, in which case `ssh` takes
/// them from `~/.ssh/config` or its defaults; `host` may be an alias from that file.
struct RemoteConnection: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = ""
    var host = ""
    var user = ""
    var port: Int?
    /// Private key to use instead of the ones ssh would pick.
    var keyPath: String?
    /// Folder to open after connecting; empty for the login folder.
    var initialPath = ""

    var title: String { name.isEmpty ? host : name }

    /// Identifies the login; connections with the same key share one session.
    var key: String {
        (user.isEmpty ? "" : user + "@") + host.lowercased() + (port.map { ":\($0)" } ?? "")
    }

    /// URL of a folder on this server.
    func url(path: String) -> URL {
        var components = URLComponents()
        components.scheme = "sftp"
        components.host = host.lowercased()
        components.user = user.isEmpty ? nil : user
        components.port = port
        components.path = path.hasPrefix("/") ? path : "/" + path
        return components.url!.normalizedFileURL
    }

    /// The login an `sftp://` URL refers to.
    init?(url: URL) {
        guard url.isRemote, let host = url.host(percentEncoded: false), !host.isEmpty else { return nil }
        self.host = host
        user = url.user(percentEncoded: false) ?? ""
        port = url.port
    }

    init() {}

    /// Why this can't be used to connect, or nil when it can.
    var problem: String? {
        if host.isEmpty { return "Enter a server." }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters).union(CharacterSet(charactersIn: "/@"))
        // ssh would read a leading dash as an option.
        if host.hasPrefix("-") || host.rangeOfCharacter(from: forbidden) != nil { return "“\(host)” isn't a valid server name." }
        if user.hasPrefix("-") || user.rangeOfCharacter(from: forbidden) != nil { return "“\(user)” isn't a valid user name." }
        if let port, !(1...65_535).contains(port) { return "The port must be between 1 and 65535." }
        return nil
    }

    /// Arguments that make `ssh` start the server's SFTP subsystem.
    func sshArguments(extra: [String] = []) -> [String] {
        // ssh uses the first value given for an option, so `extra` can override the ones below.
        var arguments = extra + [
            "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
            "-o", "ClearAllForwardings=yes", "-o", "PermitLocalCommand=no", "-o", "RemoteCommand=none",
            "-o", "StrictHostKeyChecking=ask", "-T",
        ]
        if let port { arguments += ["-p", String(port)] }
        if !user.isEmpty { arguments += ["-l", user] }
        if let keyPath, !keyPath.isEmpty {
            arguments += ["-i", (keyPath as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"]
        }
        return arguments + ["-s", "--", host, "sftp"]
    }
}

/// Saved servers, shown in the sidebar and shared by all windows.
@Observable
final class ConnectionStore {
    static let shared = ConnectionStore()
    private static let key = "remoteConnections"

    private(set) var connections: [RemoteConnection] {
        didSet {
            if let data = try? JSONEncoder().encode(connections) { defaults.set(data, forKey: Self.key) }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        connections = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([RemoteConnection].self, from: $0) } ?? []
    }

    /// Adds a connection or replaces the one with the same id.
    func save(_ connection: RemoteConnection) {
        if let index = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[index] = connection
        } else {
            connections.append(connection)
        }
    }

    func remove(_ connection: RemoteConnection) {
        connections.removeAll { $0.id == connection.id }
    }

    func move(from source: IndexSet, to destination: Int) {
        connections.move(fromOffsets: source, toOffset: destination)
    }

    /// Host aliases from the user's ssh configuration, without patterns.
    static func sshConfigHosts(at path: String = NSHomeDirectory() + "/.ssh/config") -> [String] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var hosts: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard words.first?.lowercased() == "host" else { continue }
            for word in words.dropFirst() where !word.contains(where: { "*?!\"#".contains($0) }) && !hosts.contains(String(word)) {
                hosts.append(String(word))
            }
        }
        return hosts
    }
}

/// Server passwords and key passphrases in the user's login keychain.
enum RemoteKeychain {
    private static let service = "Pilot SFTP"

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    static func secret(for account: String) -> String? {
        var result: CFTypeRef?
        let request = query(account).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setSecret(_ secret: String, for account: String) {
        let update = [kSecValueData: Data(secret.utf8)]
        if SecItemUpdate(query(account) as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(account).merging(update) { $1 } as CFDictionary, nil)
        }
    }

    static func removeSecret(for account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
