import Foundation
import Network

/// The Mac's connection to a phone running RouteFM. Calls are serialized: one request in flight at a time.
public actor LinkClient {
    public nonisolated let deviceName: String
    private let channel: LinkChannel
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private init(deviceName: String, channel: LinkChannel) {
        self.deviceName = deviceName
        self.channel = channel
    }

    /// Connects and says hello. Fails when the phone uses a different pairing secret (another Apple Account).
    public static func connect(to endpoint: NWEndpoint, secret: Data, clientName: String) async throws -> LinkClient {
        let channel = LinkChannel(NWConnection(to: endpoint, using: LinkParameters.make(secret: secret)))
        do {
            try await channel.start()
            try await channel.send(LinkRequest.hello(clientName: clientName, version: linkProtocolVersion))
            switch try await channel.receive(LinkResponse.self).0 {
            case .hello(let deviceName, let version):
                guard version == linkProtocolVersion else { throw LinkError.incompatibleVersion(version) }
                return LinkClient(deviceName: deviceName, channel: channel)
            case .failure(let message):
                throw LinkError.remote(message)
            default:
                throw LinkError.unexpectedResponse
            }
        } catch {
            await channel.cancel()
            throw error
        }
    }

    public func mediaItems() async throws -> [LinkMediaItem] {
        try await exclusively {
            try await channel.send(LinkRequest.listMedia)
            guard case .media(let items) = try await reply() else { throw LinkError.unexpectedResponse }
            return items
        }
    }

    public func thumbnail(for id: String, maxPixelSize: Int = 256) async throws -> Data {
        try await exclusively {
            try await channel.send(LinkRequest.thumbnail(id: id, maxPixelSize: maxPixelSize))
            let (response, body) = try await channel.receive(LinkResponse.self)
            if case .failure(let message) = response { throw LinkError.remote(message) }
            guard case .thumbnail = response else { throw LinkError.unexpectedResponse }
            return body
        }
    }

    /// Copies the original file into `directory`; picks "Name 2.ext" etc. unless `overwrite` is set.
    public func download(_ id: String, to directory: URL, overwrite: Bool = false) async throws -> URL {
        try await exclusively {
            try await channel.send(LinkRequest.download(id: id))
            guard case .fileStart(let name, _) = try await reply() else { throw LinkError.unexpectedResponse }
            let destination = overwrite ? directory.appending(path: name) : Self.availableURL(for: name, in: directory)
            let partial = directory.appending(path: ".\(destination.lastPathComponent).routefm-partial")
            FileManager.default.createFile(atPath: partial.path(percentEncoded: false), contents: nil)
            let handle = try FileHandle(forWritingTo: partial)
            do {
                defer { try? handle.close() }
                while true {
                    let (response, body) = try await channel.receive(LinkResponse.self)
                    switch response {
                    case .fileChunk: try handle.write(contentsOf: body)
                    case .fileEnd:
                        try handle.close()
                        if overwrite { try? FileManager.default.removeItem(at: destination) }
                        try FileManager.default.moveItem(at: partial, to: destination)
                        return destination
                    case .failure(let message): throw LinkError.remote(message)
                    default: throw LinkError.unexpectedResponse
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: partial)
                throw error
            }
        }
    }

    /// Tells the phone a multi-file copy is starting, so it can keep running with the screen locked.
    public func beginTransfer(itemCount: Int) async throws {
        try await exclusively {
            try await channel.send(LinkRequest.beginTransfer(itemCount: itemCount))
            guard case .ok = try await reply() else { throw LinkError.unexpectedResponse }
        }
    }

    public func endTransfer() async throws {
        try await exclusively {
            try await channel.send(LinkRequest.endTransfer)
            guard case .ok = try await reply() else { throw LinkError.unexpectedResponse }
        }
    }

    public func close() async {
        await channel.cancel()
    }

    private func reply() async throws -> LinkResponse {
        let response = try await channel.receive(LinkResponse.self).0
        if case .failure(let message) = response { throw LinkError.remote(message) }
        return response
    }

    /// Actor methods can interleave at `await`s; this keeps request/response pairs together on the wire.
    private func exclusively<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        while isBusy {
            await withCheckedContinuation { waiters.append($0) }
        }
        isBusy = true
        defer {
            isBusy = false
            if !waiters.isEmpty { waiters.removeFirst().resume() }
        }
        return try await body()
    }

    static func availableURL(for name: String, in directory: URL) -> URL {
        let candidate = directory.appending(path: name)
        guard FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) else { return candidate }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        for index in 2... {
            let numbered = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            let url = directory.appending(path: numbered)
            if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }
        }
        return candidate
    }
}
