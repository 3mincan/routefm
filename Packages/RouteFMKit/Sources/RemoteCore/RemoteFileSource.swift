import Foundation

/// An item on a server. Paths use "/" separators and are what the source expects back.
public struct RemoteItem: Hashable, Sendable {
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int64?
    public let modified: Date?

    public init(name: String, path: String, isDirectory: Bool, size: Int64? = nil, modified: Date? = nil) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modified = modified
    }
}

/// A connected server browsable in a pane (SFTP, WebDAV, S3).
public protocol RemoteFileSource: Sendable {
    /// Where browsing starts.
    var rootPath: String { get }
    func list(_ path: String) async throws -> [RemoteItem]
    func download(_ path: String, to local: URL) async throws
    func upload(_ local: URL, to path: String) async throws
    func createDirectory(_ path: String) async throws
    /// Folders are removed with their contents.
    func delete(_ item: RemoteItem) async throws
    func rename(_ item: RemoteItem, to newPath: String) async throws
    func disconnect() async
}

public enum RemotePath {
    public static func join(_ base: String, _ name: String) -> String {
        if base.isEmpty { return name }
        return base.hasSuffix("/") ? base + name : base + "/" + name
    }

    /// "/home/me" → "/home", "/home" → "/", S3-style "a/b/" → "a/", "a/" → "".
    public static func parent(of path: String) -> String {
        var trimmed = path
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let slash = trimmed.lastIndex(of: "/") else { return "" }
        if slash == trimmed.startIndex { return "/" }
        let parent = String(trimmed[..<slash])
        return path.hasSuffix("/") && !path.hasPrefix("/") ? parent + "/" : parent
    }

    public static func name(of path: String) -> String {
        var trimmed = path
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed.split(separator: "/").last.map(String.init) ?? trimmed
    }
}

extension RemoteFileSource {
    /// Downloads a file or a whole folder into `folder`; returns the local item.
    public func download(_ item: RemoteItem, into folder: URL) async throws -> URL {
        let target = folder.appending(path: item.name, directoryHint: item.isDirectory ? .isDirectory : .notDirectory)
        if item.isDirectory {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            for child in try await list(item.path) {
                try Task.checkCancellation()
                _ = try await download(child, into: target)
            }
        } else {
            try await download(item.path, to: target)
        }
        return target
    }

    /// Uploads a local file or folder into the remote folder `folder`.
    public func upload(_ local: URL, into folder: String) async throws {
        let path = RemotePath.join(folder, local.lastPathComponent)
        if (try? local.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            try await createDirectory(path)
            for child in try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                try Task.checkCancellation()
                try await upload(child, into: path)
            }
        } else {
            try await upload(local, to: path)
        }
    }
}
