import Foundation
import Observation
import RemoteCore

/// Open server connections, shared by every folder screen and transfer, so browsing deeper doesn't
/// reconnect. Dropped when the app goes to the background.
@MainActor
@Observable
final class RemoteSessions {
    private let connections: RemoteConnections
    @ObservationIgnored private var sources: [UUID: any RemoteFileSource] = [:]
    @ObservationIgnored private var connecting: [UUID: Task<any RemoteFileSource, Error>] = [:]

    init(connections: RemoteConnections) {
        self.connections = connections
    }

    func connection(_ id: UUID) -> RemoteConnection? {
        connections.all.first { $0.id == id }
    }

    func source(for id: UUID) async throws -> any RemoteFileSource {
        if let source = sources[id] { return source }
        if let pending = connecting[id] { return try await pending.value }
        guard let connection = connection(id) else { throw RemoteError.notFound }
        let connections = connections
        let task = Task { try await connections.connect(connection) }
        connecting[id] = task
        defer { connecting[id] = nil }
        let source = try await task.value
        sources[id] = source
        return source
    }

    /// Resolves a route to a location `RouteTransfer` can use.
    func location(for route: BrowseRoute) async throws -> RouteLocation {
        switch route {
        case .local(let url):
            return .local(url)
        case .remote(let id, let path):
            let source = try await source(for: id)
            return .remote(source, server: id, path: path.isEmpty ? source.rootPath : path)
        }
    }

    /// After editing a server, its next use reconnects with the new settings.
    func forget(_ id: UUID) {
        guard let source = sources.removeValue(forKey: id) else { return }
        Task { await source.disconnect() }
    }

    func disconnectAll() {
        for id in Array(sources.keys) { forget(id) }
    }
}
