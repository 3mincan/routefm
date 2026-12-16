import Foundation
import Network

/// The Mac's connection to a phone running RouteFM. Calls are serialized: one request in flight at a time.
public actor LinkClient {
    public nonisolated let deviceName: String
    /// Optional requests the phone understands.
    public nonisolated let features: Set<LinkFeature>
    private let channel: LinkChannel
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private init(deviceName: String, features: Set<LinkFeature>, channel: LinkChannel) {
        self.deviceName = deviceName
        self.features = features
        self.channel = channel
    }

    /// Connects and says hello. Fails when the phone uses a different pairing secret (another Apple Account).
    public static func connect(to endpoint: NWEndpoint, secret: Data, clientName: String) async throws -> LinkClient {
        let channel = LinkChannel(NWConnection(to: endpoint, using: LinkParameters.make(secret: secret)))
        do {
            try await channel.start()
            try await channel.send(LinkRequest.hello(clientName: clientName, version: linkProtocolVersion))
            switch try await channel.receive(LinkResponse.self).0 {
            case .hello(let deviceName, let version, let features):
                guard version == linkProtocolVersion else { throw LinkError.incompatibleVersion(version) }
                return LinkClient(deviceName: deviceName, features: Set((features ?? []).compactMap(LinkFeature.init)), channel: channel)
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

    /// Changes whenever photos are added or removed on the phone; `nil` if the phone cannot tell.
    public func libraryRevision() async throws -> Int? {
        guard features.contains(.libraryRevision) else { return nil }
        return try await exclusively {
            try await channel.send(LinkRequest.libraryRevision)
            guard case .libraryRevision(let revision) = try await reply() else { throw LinkError.unexpectedResponse }
            return revision
        }
    }

    /// Copies the original file into `directory`; picks "Name 2.ext" etc. unless `overwrite` is set.
    /// `progress` gets the bytes received so far and the file's size after every chunk.
    /// Cancelling mid-file closes the connection (the rest of the file is still on the wire); reconnect after.
    public func download(
        _ id: String,
        to directory: URL,
        overwrite: Bool = false,
        progress: (@MainActor @Sendable (_ received: Int64, _ size: Int64) -> Void)? = nil
    ) async throws -> URL {
        try await exclusively {
            try await channel.send(LinkRequest.download(id: id))
            guard case .fileStart(let name, let size) = try await reply() else { throw LinkError.unexpectedResponse }
            var received: Int64 = 0
            await progress?(0, size)
            let destination = overwrite ? directory.appending(path: name) : Self.availableURL(for: name, in: directory)
            let partial = directory.appending(path: ".\(destination.lastPathComponent).routefm-partial")
            FileManager.default.createFile(atPath: partial.path(percentEncoded: false), contents: nil)
            let handle = try FileHandle(forWritingTo: partial)
            do {
                defer { try? handle.close() }
                while true {
                    let (response, body) = try await channel.receive(LinkResponse.self)
                    switch response {
                    case .fileChunk:
                        try handle.write(contentsOf: body)
                        received += Int64(body.count)
                        await progress?(received, size)
                        if Task.isCancelled {
                            await channel.cancel()
                            throw CancellationError()
                        }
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

    /// Sends a photo or video to the phone, which adds it to its library. Needs `LinkFeature.saveToPhotos`.
    /// `progress` gets the bytes sent so far and the file's size after every chunk.
    /// Cancelling mid-file closes the connection (the phone is still waiting for the rest); reconnect after.
    public func upload(
        _ file: URL,
        progress: (@MainActor @Sendable (_ sent: Int64, _ size: Int64) -> Void)? = nil
    ) async throws {
        guard features.contains(.saveToPhotos) else { throw CocoaError(.featureUnsupported) }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = Int64(try handle.seekToEnd())
        try handle.seek(toOffset: 0)
        try await exclusively {
            try await channel.send(LinkRequest.uploadStart(name: file.lastPathComponent, size: size))
            var sent: Int64 = 0
            await progress?(0, size)
            do {
                while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    try await channel.send(LinkRequest.uploadChunk, body: chunk)
                    sent += Int64(chunk.count)
                    await progress?(sent, size)
                    try Task.checkCancellation()
                }
            } catch {
                // The phone is mid-file; the connection can't be used for anything else.
                await channel.cancel()
                throw error
            }
            try await channel.send(LinkRequest.uploadEnd)
            guard case .ok = try await reply() else { throw LinkError.unexpectedResponse }
        }
    }

    /// Tells the phone a multi-file copy is starting, so it can keep running with the screen locked.
    public func beginTransfer(itemCount: Int, toPhone: Bool = false) async throws {
        try await exclusively {
            try await channel.send(LinkRequest.beginTransfer(itemCount: itemCount, toPhone: toPhone ? true : nil))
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
