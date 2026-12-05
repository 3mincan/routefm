import FileCore
import Foundation

/// A folder items can be routed to or from: on this device, or on a connected server.
public enum RouteLocation: Sendable {
    case local(URL)
    /// `server` identifies the connection, so two locations on the same server can move by renaming.
    case remote(any RemoteFileSource, server: UUID, path: String)
}

/// One item being routed.
public enum RouteItem: Sendable, Hashable {
    case local(URL)
    case remote(RemoteItem)

    public var name: String {
        switch self {
        case .local(let url): url.lastPathComponent
        case .remote(let item): item.name
        }
    }
}

/// Copies or moves items between any two locations: local ↔ local, local ↔ server, server ↔ server.
///
/// Name clashes keep both ("name 2.ext"), never overwrite. Local-only operations can be undone; anything
/// that touches a server can't (servers have no Trash), and a move from a server deletes the original
/// only after the copy succeeded.
public struct RouteTransfer: Sendable {
    public enum Mode: Sendable {
        case copy, move
    }

    public struct Result: Sendable {
        /// Names of the items at the destination.
        public var names: [String] = []
        /// Undo steps for local → local transfers.
        public var undo: [FileOperations.UndoStep] = []
        public var failures: [String] = []
    }

    private let operations: FileOperations

    public init(operations: FileOperations = FileOperations()) {
        self.operations = operations
    }

    public func run(
        _ items: [RouteItem],
        to destination: RouteLocation,
        from source: RouteLocation,
        mode: Mode,
        progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async -> Result {
        var result = Result()
        progress(0, items.count)
        for (index, item) in items.enumerated() {
            do {
                try Task.checkCancellation()
                try await route(item, from: source, to: destination, mode: mode, into: &result)
            } catch is CancellationError {
                break
            } catch {
                result.failures.append("\(item.name): \(error.localizedDescription)")
            }
            progress(index + 1, items.count)
        }
        return result
    }

    private func route(_ item: RouteItem, from source: RouteLocation, to destination: RouteLocation,
                       mode: Mode, into result: inout Result) async throws {
        switch (item, source, destination) {
        case (.local(let url), .local, .local(let folder)):
            let done = mode == .move ? await operations.move([url], into: folder) : await operations.copy([url], into: folder)
            if let failure = done.failures.first { throw RouteError.failed(failure) }
            result.names += done.items.map(\.lastPathComponent)
            result.undo = done.undo + result.undo

        case (.local(let url), .local, .remote(let server, _, let folder)):
            let name = try await upload(url, to: server, folder: folder)
            result.names.append(name)
            if mode == .move {
                let trashed = await operations.moveToTrash([url])
                if let failure = trashed.failures.first { throw RouteError.failed(failure) }
            }

        case (.remote(let remote), .remote(let server, _, _), .local(let folder)):
            let local = try await downloadToTemporary(remote, from: server)
            defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) }
            let moved = await operations.move([local], into: folder)
            if let failure = moved.failures.first { throw RouteError.failed(failure) }
            result.names += moved.items.map(\.lastPathComponent)
            if mode == .move { try await server.delete(remote) }

        case (.remote(let remote), .remote(let from, let fromID, _), .remote(let to, let toID, let folder)):
            if mode == .move, fromID == toID {
                guard RemotePath.parent(of: remote.path) != folder else { return }
                if remote.isDirectory, Self.contains(folder: remote.path, path: folder) { throw RouteError.intoItself }
                let existing = Set(try await to.list(folder).map(\.name))
                let name = Self.uniqueName(remote.name, existing: existing)
                try await to.rename(remote, to: RemotePath.join(folder, name) + (remote.isDirectory && remote.path.hasSuffix("/") ? "/" : ""))
                result.names.append(name)
            } else {
                let local = try await downloadToTemporary(remote, from: from)
                defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) }
                result.names.append(try await upload(local, to: to, folder: folder))
                if mode == .move { try await from.delete(remote) }
            }

        default:
            throw RouteError.mismatchedSource
        }
    }

    /// Uploads a file or folder under a name that doesn't clash with what's in `folder`; returns the name.
    private func upload(_ url: URL, to server: any RemoteFileSource, folder: String) async throws -> String {
        let existing = Set(try await server.list(folder).map(\.name))
        let name = Self.uniqueName(url.lastPathComponent, existing: existing)
        if name == url.lastPathComponent {
            try await server.upload(url, into: folder)
        } else {
            let staging = URL.temporaryDirectory.appending(path: "Route-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let renamed = staging.appending(path: name)
            try FileManager.default.copyItem(at: url, to: renamed)
            try await server.upload(renamed, into: folder)
        }
        return name
    }

    private func downloadToTemporary(_ item: RemoteItem, from server: any RemoteFileSource) async throws -> URL {
        let staging = URL.temporaryDirectory.appending(path: "Route-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        return try await server.download(item, into: staging)
    }

    /// "name.ext", then "name 2.ext", "name 3.ext", … — the first not in `existing`.
    public static func uniqueName(_ name: String, existing: Set<String>) -> String {
        guard existing.contains(name) else { return name }
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        for index in 2... {
            let candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            if !existing.contains(candidate) { return candidate }
        }
        return name
    }

    static func contains(folder: String, path: String) -> Bool {
        let trimmed = { (value: String) in value.hasSuffix("/") ? String(value.dropLast()) : value }
        let base = trimmed(folder), target = trimmed(path)
        return target == base || target.hasPrefix(base + "/")
    }
}

public enum RouteError: LocalizedError, Equatable {
    case failed(String)
    case intoItself
    case mismatchedSource

    public var errorDescription: String? {
        switch self {
        case .failed(let message): message
        case .intoItself: String(localized: "A folder can’t be moved into itself.")
        case .mismatchedSource: String(localized: "These items can’t be routed from here.")
        }
    }
}
