import SwiftUI

/// Form for connecting to an SFTP server and saving it to the sidebar.
struct ConnectSheet: View {
    let browser: BrowserModel
    /// Saved connection being edited, if any.
    let existing: RemoteConnection?

    @State private var connection = RemoteConnection()
    @State private var port = ""
    @State private var password = ""
    @State private var savesPassword = false
    @State private var savesConnection = true
    @State private var error: String?
    @State private var attempt: Task<Void, Never>?
    @State private var configHosts: [String] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "Connect to Server" : "Edit Connection").font(.headline)

            Form {
                HStack {
                    TextField("Server:", text: $connection.host, prompt: Text("sftp.example.com"))
                    if !configHosts.isEmpty {
                        Menu("") {
                            ForEach(configHosts, id: \.self) { host in Button(host) { connection.host = host } }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Servers from ~/.ssh/config")
                    }
                }
                TextField("User:", text: $connection.user, prompt: Text("From ssh configuration"))
                TextField("Port:", text: $port, prompt: Text("22"))
                SecureField("Password:", text: $password, prompt: Text("Not needed with a key"))
                Toggle("Save password in keychain", isOn: $savesPassword)
                    .disabled(password.isEmpty)
                LabeledContent("Private key:") {
                    HStack {
                        Text(connection.keyPath.map { ($0 as NSString).lastPathComponent } ?? "Automatic")
                            .foregroundStyle(connection.keyPath == nil ? .secondary : .primary)
                        Button("Choose…", action: chooseKey)
                        if connection.keyPath != nil { Button("Clear") { connection.keyPath = nil } }
                    }
                }
                TextField("Folder:", text: $connection.initialPath, prompt: Text("Login folder"))
                if existing == nil { Toggle("Save to sidebar", isOn: $savesConnection) }
                if existing != nil || savesConnection {
                    TextField("Name:", text: $connection.name, prompt: Text(connection.host.isEmpty ? "Same as server" : connection.host))
                }
            }
            .disabled(attempt != nil)

            if let error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if attempt != nil {
                    ProgressView().controlSize(.small)
                    Text("Connecting…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    if attempt != nil { RemoteSessions.shared.disconnect(connection.key) }
                    attempt?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                if existing != nil {
                    Button("Save") { if prepare() { store(); dismiss() } }
                        .disabled(attempt != nil)
                }
                Button("Connect", action: connect)
                    .keyboardShortcut(.defaultAction)
                    .disabled(connection.host.isEmpty || attempt != nil)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            configHosts = ConnectionStore.sshConfigHosts()
            guard let existing else { return }
            connection = existing
            port = existing.port.map(String.init) ?? ""
        }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        panel.showsHiddenFiles = true
        panel.message = "Choose a private key"
        if panel.runModal() == .OK, let url = panel.url { connection.keyPath = url.path }
    }

    /// Takes over the port text and checks the input.
    private func prepare() -> Bool {
        connection.host = connection.host.trimmingCharacters(in: .whitespaces)
        connection.user = connection.user.trimmingCharacters(in: .whitespaces)
        let port = port.trimmingCharacters(in: .whitespaces)
        connection.port = port.isEmpty ? nil : Int(port) ?? -1
        error = connection.problem
        return error == nil
    }

    private func store() {
        ConnectionStore.shared.save(connection)
        if savesPassword, !password.isEmpty { RemoteKeychain.setSecret(password, for: connection.key) }
    }

    private func connect() {
        guard prepare() else { return }
        if !password.isEmpty { RemoteSessions.shared.remember(password, for: connection) }
        attempt = Task {
            defer { attempt = nil }
            do {
                try await browser.connect(connection)
                if existing != nil || savesConnection { store() }
                dismiss()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
