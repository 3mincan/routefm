import Foundation
import Observation

/// Saved connections (settings in UserDefaults, secrets in the Keychain).
@MainActor
@Observable
public final class RemoteConnections {
    public private(set) var all: [RemoteConnection] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String
    @ObservationIgnored public let secrets: RemoteSecretStore

    public init(defaults: UserDefaults = .standard, key: String = "remoteConnections", secrets: RemoteSecretStore = .init()) {
        self.defaults = defaults
        self.key = key
        self.secrets = secrets
        all = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([RemoteConnection].self, from: $0) } ?? []
    }

    public func save(_ connection: RemoteConnection, secret: RemoteSecret) throws {
        try secrets.save(secret, for: connection.id)
        if let index = all.firstIndex(where: { $0.id == connection.id }) {
            all[index] = connection
        } else {
            all.append(connection)
        }
        persist()
    }

    public func remove(_ connection: RemoteConnection) {
        secrets.delete(for: connection.id)
        all.removeAll { $0.id == connection.id }
        persist()
    }

    /// Opens a connection; for SFTP the host key seen on first connect is pinned for next time.
    public func connect(_ connection: RemoteConnection) async throws -> any RemoteFileSource {
        let secret = secrets.secret(for: connection.id)
        switch connection.kind {
        case .webdav:
            return try WebDAVFileSource(connection: connection, secret: secret)
        case .s3:
            return try S3FileSource(connection: connection, secret: secret)
        case .sftp:
            let source = try await SFTPFileSource.connect(connection, secret: secret)
            if connection.knownHostKey == nil, !source.hostKey.isEmpty, let index = all.firstIndex(where: { $0.id == connection.id }) {
                all[index].knownHostKey = source.hostKey
                persist()
            }
            return source
        }
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
    }
}
