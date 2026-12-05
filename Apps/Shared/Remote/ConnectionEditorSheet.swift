import FileCore
import RemoteCore
import SwiftUI

/// Add or edit a server. Secrets go to the Keychain; "Test" connects and lists the start folder.
struct ConnectionEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var connection: RemoteConnection
    @State private var secret = RemoteSecret()
    @State private var isPickingKey = false
    @State private var test: Result<String, Error>?
    @State private var isTesting = false
    @State private var saveError: String?

    init(connection: RemoteConnection) {
        _connection = State(initialValue: connection)
    }

    var body: some View {
        FormSheet(title: isNew ? String(localized: "New Server") : String(localized: "Edit Server"),
                  confirmTitle: String(localized: "Save"), onConfirm: save) {
            Form {
                TextField("Name", text: $connection.name, prompt: Text("My server"))
                Picker("Type", selection: $connection.kind) {
                    ForEach(RemoteConnection.Kind.allCases) { Text($0.displayName).tag($0) }
                }
                switch connection.kind {
                case .sftp: sftpFields
                case .webdav: webDAVFields
                case .s3: s3Fields
                }
            }
            .formStyle(.grouped)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                switch test {
                case .success(let message): Label(message, systemImage: "checkmark.circle").foregroundStyle(.green)
                case .failure(let error): Label(error.localizedDescription, systemImage: "xmark.octagon").foregroundStyle(.red)
                case nil: EmptyView()
                }
                if let saveError { Text(saveError).foregroundStyle(.red) }
                HStack {
                    Button("Test Connection", action: runTest)
                        .disabled(isTesting)
                    if isTesting { ProgressView() }
                }
            }
            .padding(.vertical, 8)
        }
        .onAppear { secret = model.remoteConnections.secrets.secret(for: connection.id) }
        .fileImporter(isPresented: $isPickingKey, allowedContentTypes: [.data, .text]) { result in
            if case .success(let url) = result {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                secret.privateKey = try? String(contentsOf: url, encoding: .utf8)
            }
        }
        #if os(macOS)
        .fileDialogDefaultDirectory(URL(filePath: UserDirectoriesHome.path + "/.ssh", directoryHint: .isDirectory))
        #endif
    }

    private var isNew: Bool { !model.remoteConnections.all.contains { $0.id == connection.id } }

    @ViewBuilder private var sftpFields: some View {
        TextField("Host", text: $connection.host, prompt: Text("server.example.com"))
            .urlField()
        TextField("Port", value: $connection.port, format: .number.grouping(.never))
        TextField("User", text: $connection.username)
            .plainField()
        Picker("Sign in with", selection: $connection.authentication) {
            Text("Password").tag(RemoteConnection.SFTPAuthentication.password)
            Text("Private Key").tag(RemoteConnection.SFTPAuthentication.privateKey)
        }
        switch connection.authentication {
        case .password:
            SecureField("Password", text: optional(\.password))
        case .privateKey:
            LabeledContent("Private key") {
                HStack {
                    Text(secret.privateKey?.isEmpty == false ? "Loaded" : "None").foregroundStyle(.secondary)
                    Button("Choose Key File…") { isPickingKey = true }
                }
            }
            SecureField("Passphrase", text: optional(\.passphrase), prompt: Text("If the key has one"))
        }
        if connection.knownHostKey != nil {
            LabeledContent("Host key") {
                Button("Forget Saved Host Key") { connection.knownHostKey = nil }
            }
        }
    }

    @ViewBuilder private var webDAVFields: some View {
        TextField("Folder URL", text: $connection.url, prompt: Text("https://cloud.example.com/remote.php/dav/files/me/"))
            .urlField()
        TextField("User", text: $connection.username)
            .plainField()
        SecureField("Password", text: optional(\.password), prompt: Text("App password recommended"))
    }

    @ViewBuilder private var s3Fields: some View {
        LabeledContent("Endpoint") {
            HStack {
                TextField("Endpoint", text: $connection.endpoint).labelsHidden()
                    .urlField()
                Menu("Presets") {
                    Button("Amazon S3") { connection.endpoint = "https://s3.amazonaws.com" }
                    Button("Cloudflare R2") { connection.endpoint = "https://ACCOUNT_ID.r2.cloudflarestorage.com"; connection.region = "auto" }
                    Button("Backblaze B2") { connection.endpoint = "https://s3.us-west-004.backblazeb2.com"; connection.region = "us-west-004" }
                    Button("MinIO (local)") { connection.endpoint = "http://localhost:9000" }
                }
                .fixedSize()
            }
        }
        TextField("Region", text: $connection.region)
        TextField("Bucket", text: $connection.bucket)
            .plainField()
        TextField("Access key ID", text: $connection.accessKeyID)
            .plainField()
        SecureField("Secret access key", text: optional(\.s3SecretKey))
    }

    private func optional(_ keyPath: WritableKeyPath<RemoteSecret, String?>) -> Binding<String> {
        Binding { secret[keyPath: keyPath] ?? "" } set: { secret[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
    }

    private var namedConnection: RemoteConnection {
        var named = connection
        if named.name.trimmingCharacters(in: .whitespaces).isEmpty { named.name = named.summary }
        return named
    }

    private func save() {
        do {
            try model.remoteConnections.save(namedConnection, secret: secret)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Saves (so the Keychain has the secret), connects, lists the start folder, disconnects.
    private func runTest() {
        isTesting = true
        test = nil
        Task {
            defer { isTesting = false }
            do {
                try model.remoteConnections.save(namedConnection, secret: secret)
                let source = try await model.remoteConnections.connect(namedConnection)
                let count = try await source.list(source.rootPath).count
                await source.disconnect()
                if let pinned = model.remoteConnections.all.first(where: { $0.id == connection.id })?.knownHostKey {
                    connection.knownHostKey = pinned
                }
                test = .success(String(localized: "Connected · \(count) items in the start folder"))
            } catch {
                test = .failure(error)
            }
        }
    }
}

#if os(macOS)
/// The real home folder (for the key picker's start location).
private enum UserDirectoriesHome {
    static var path: String {
        let path = UserDirectories.home.path(percentEncoded: false)
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
#endif
