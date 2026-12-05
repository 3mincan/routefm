import Citadel
import Crypto
import Foundation
import NIOCore
import NIOSSH

/// SFTP over SSH (Citadel). The server's host key is pinned on first use.
public actor SFTPFileSource: RemoteFileSource {
    public nonisolated let rootPath: String
    /// The server's host key as presented this time (store it on first connect).
    public nonisolated let hostKey: String
    /// Not `Sendable`; only touched from this actor (and handed to Citadel to close).
    private nonisolated(unsafe) let client: SSHClient
    private let sftp: SFTPClient

    private init(client: SSHClient, sftp: SFTPClient, rootPath: String, hostKey: String) {
        self.client = client
        self.sftp = sftp
        self.rootPath = rootPath
        self.hostKey = hostKey
    }

    public static func connect(_ connection: RemoteConnection, secret: RemoteSecret) async throws -> SFTPFileSource {
        let (client, hostKey) = try await SSHConnector.connect(connection, secret: secret)
        let sftp = try await client.openSFTP()
        let home = (try? await sftp.getRealPath(atPath: ".")) ?? "/"
        return SFTPFileSource(client: client, sftp: sftp, rootPath: home, hostKey: hostKey)
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        let names = try await sftp.listDirectory(atPath: path)
        return names.flatMap(\.components).compactMap { component in
            guard component.filename != ".", component.filename != ".." else { return nil }
            let attributes = component.attributes
            let isDirectory = attributes.permissions.map { $0 & 0o170000 == 0o040000 } ?? component.longname.hasPrefix("d")
            return RemoteItem(
                name: component.filename,
                path: RemotePath.join(path, component.filename),
                isDirectory: isDirectory,
                size: isDirectory ? nil : attributes.size.map(Int64.init),
                modified: attributes.accessModificationTime?.modificationTime
            )
        }
    }

    public func download(_ path: String, to local: URL) async throws {
        FileManager.default.createFile(atPath: local.path(percentEncoded: false), contents: nil)
        let handle = try FileHandle(forWritingTo: local)
        defer { try? handle.close() }
        try await sftp.withFile(filePath: path, flags: .read) { file in
            var offset: UInt64 = 0
            while true {
                try Task.checkCancellation()
                var chunk = try await file.read(from: offset, length: 256 * 1024)
                guard chunk.readableBytes > 0, let bytes = chunk.readBytes(length: chunk.readableBytes) else { break }
                try handle.write(contentsOf: bytes)
                offset += UInt64(bytes.count)
            }
        }
    }

    public func upload(_ local: URL, to path: String) async throws {
        let handle = try FileHandle(forReadingFrom: local)
        defer { try? handle.close() }
        try await sftp.withFile(filePath: path, flags: [.write, .create, .truncate]) { file in
            var offset: UInt64 = 0
            while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty {
                try Task.checkCancellation()
                try await file.write(ByteBuffer(bytes: data), at: offset)
                offset += UInt64(data.count)
            }
        }
    }

    public func createDirectory(_ path: String) async throws {
        try await sftp.createDirectory(atPath: path)
    }

    public func delete(_ item: RemoteItem) async throws {
        if item.isDirectory {
            for child in try await list(item.path) { try await delete(child) }
            try await sftp.rmdir(at: item.path)
        } else {
            try await sftp.remove(at: item.path)
        }
    }

    public func rename(_ item: RemoteItem, to newPath: String) async throws {
        try await sftp.rename(at: item.path, to: newPath)
    }

    public func disconnect() async {
        try? await sftp.close()
        try? await client.close()
    }
}

/// Trust on first use: accepts any key when none is pinned yet, otherwise only the pinned one.
final class HostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let expected: String?
    private let lock = NSLock()
    private var _presented: String?
    private var _mismatch = false

    init(expected: String?) {
        self.expected = expected.flatMap { $0.isEmpty ? nil : $0 }
    }

    var presented: String? { lock.withLock { _presented } }
    var mismatch: Bool { lock.withLock { _mismatch } }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let key = String(openSSHPublicKey: hostKey)
        let accepted = expected == nil || expected == key
        lock.withLock {
            _presented = key
            _mismatch = !accepted
        }
        if accepted {
            validationCompletePromise.succeed(())
        } else {
            validationCompletePromise.fail(RemoteError.hostKeyChanged)
        }
    }
}
