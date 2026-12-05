import Foundation

/// A saved server. Secrets (password, private key, S3 secret) live in the Keychain, see `RemoteSecretStore`.
public struct RemoteConnection: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case sftp, webdav, s3
        public var id: Self { self }

        public var displayName: String {
            switch self {
            case .sftp: "SFTP (SSH)"
            case .webdav: "WebDAV"
            case .s3: String(localized: "S3-compatible")
            }
        }
    }

    public enum SFTPAuthentication: String, Codable, CaseIterable, Sendable {
        case password, privateKey
    }

    public var id = UUID()
    public var name: String
    public var kind: Kind

    // SFTP
    public var host = ""
    public var port = 22
    public var username = ""
    public var authentication = SFTPAuthentication.password
    /// The server's host key, recorded on first connect (trust on first use, like `known_hosts`).
    public var knownHostKey: String?

    // WebDAV: full URL of the folder to start in, e.g. https://cloud.example.com/remote.php/dav/files/me/
    public var url = ""

    // S3
    public var endpoint = "https://s3.amazonaws.com"
    public var region = "us-east-1"
    public var bucket = ""
    public var accessKeyID = ""

    public init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }

    /// One-line description for lists.
    public var summary: String {
        switch kind {
        case .sftp: "\(username)@\(host)\(port == 22 ? "" : ":\(port)")"
        case .webdav: URL(string: url)?.host() ?? url
        case .s3: "\(bucket) · \(URL(string: endpoint)?.host() ?? endpoint)"
        }
    }
}

/// Secret parts of a connection, stored together as one Keychain item.
public struct RemoteSecret: Codable, Equatable, Sendable {
    public var password: String?
    /// OpenSSH private key (RSA or Ed25519).
    public var privateKey: String?
    public var passphrase: String?
    public var s3SecretKey: String?

    public init(password: String? = nil, privateKey: String? = nil, passphrase: String? = nil, s3SecretKey: String? = nil) {
        self.password = password
        self.privateKey = privateKey
        self.passphrase = passphrase
        self.s3SecretKey = s3SecretKey
    }
}

public enum RemoteError: LocalizedError, Equatable {
    case invalidSettings(String)
    case hostKeyChanged
    case unsupportedKey
    case server(status: Int, message: String)
    case unauthorized
    case notFound
    case malformedResponse

    public var errorDescription: String? {
        switch self {
        case .invalidSettings(let message): message
        case .hostKeyChanged: String(localized: "The server's identity (host key) changed since the last connection. This can mean someone is intercepting the connection. If the server was reinstalled, remove and re-add it.")
        case .unsupportedKey: String(localized: "The private key could not be read. RSA and Ed25519 keys in OpenSSH format are supported.")
        case .server(let status, let message): String(localized: "The server returned an error (\(status)). \(message)")
        case .unauthorized: String(localized: "The server rejected the user name or password.")
        case .notFound: String(localized: "The item no longer exists on the server.")
        case .malformedResponse: String(localized: "The server sent a response RouteFM could not read.")
        }
    }
}
