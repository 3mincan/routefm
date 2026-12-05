import Citadel
import Crypto
import Foundation
import NIOSSH

/// Opens an SSH connection for a saved server (SFTP browsing, the "This Mac" terminal): authenticates
/// with a password or key and pins the server's host key on first use.
enum SSHConnector {
    /// Returns the client and the host key the server presented.
    static func connect(_ connection: RemoteConnection, secret: RemoteSecret) async throws -> (SSHClient, String) {
        guard !connection.host.isEmpty, !connection.username.isEmpty else {
            throw RemoteError.invalidSettings(String(localized: "Enter a host and user name."))
        }
        let validator = HostKeyValidator(expected: connection.knownHostKey)
        do {
            let client = try await SSHClient.connect(
                host: connection.host,
                port: connection.port,
                authenticationMethod: try authentication(connection, secret: secret),
                hostKeyValidator: .custom(validator),
                reconnect: .never
            )
            return (client, validator.presented ?? "")
        } catch {
            if validator.mismatch { throw RemoteError.hostKeyChanged }
            if case SSHClientError.allAuthenticationOptionsFailed = error { throw RemoteError.unauthorized }
            throw error
        }
    }

    static func authentication(_ connection: RemoteConnection, secret: RemoteSecret) throws -> SSHAuthenticationMethod {
        switch connection.authentication {
        case .password:
            return .passwordBased(username: connection.username, password: secret.password ?? "")
        case .privateKey:
            guard let key = secret.privateKey, !key.isEmpty else { throw RemoteError.unsupportedKey }
            let passphrase = secret.passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
            if let ed25519 = try? Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: passphrase) {
                return .ed25519(username: connection.username, privateKey: ed25519)
            }
            if let rsa = try? Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: passphrase) {
                return .rsa(username: connection.username, privateKey: rsa)
            }
            throw RemoteError.unsupportedKey
        }
    }
}
