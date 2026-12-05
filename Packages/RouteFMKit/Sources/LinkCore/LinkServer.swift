import Foundation
import Network
import Observation

/// What the phone shares with the Mac.
public protocol LinkLibrary: Sendable {
    func mediaItems() async throws -> [LinkMediaItem]
    func thumbnail(for id: String, maxPixelSize: Int) async throws -> Data
    /// Writes the original file to a temporary location; the server deletes it after sending.
    func exportFile(for id: String) async throws -> URL
}

/// Advertises the phone over Bonjour and serves one Mac at a time (runs in the iOS app).
@MainActor
@Observable
public final class LinkServer {
    public enum State: Equatable, Sendable {
        case stopped
        case advertising
        case connected(clientName: String)
        case failed(String)
    }

    /// A copy the Mac announced (files sent so far / total); drives the iOS background task.
    public struct Transfer: Equatable, Sendable {
        public var sent: Int
        public let total: Int

        public init(sent: Int, total: Int) {
            self.sent = sent
            self.total = total
        }
    }

    public private(set) var state: State = .stopped
    public private(set) var transfer: Transfer? {
        didSet { if transfer != oldValue { onTransferChange?(transfer) } }
    }
    /// Called on every transfer change, also while the app is in the background (views are not).
    @ObservationIgnored public var onTransferChange: (@MainActor (Transfer?) -> Void)?
    /// True while a Mac is connected; the app may want to stay alive a little longer.
    public var isConnected: Bool {
        if case .connected = state { true } else { false }
    }
    /// The bound port once advertising (used by tests that connect without Bonjour).
    public private(set) var port: NWEndpoint.Port?

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var session: Task<Void, Never>?

    public init() {}

    public func start(secret: Data, deviceName: String, library: some LinkLibrary, advertise: Bool = true) throws {
        stop()
        let listener = try NWListener(using: LinkParameters.make(secret: secret))
        if advertise {
            listener.service = NWListener.Service(name: deviceName, type: linkServiceType)
        }
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.listenerChanged(state) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection, deviceName: deviceName, library: library) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    public func stop() {
        session?.cancel()
        session = nil
        listener?.cancel()
        listener = nil
        port = nil
        state = .stopped
        transfer = nil
    }

    private func listenerChanged(_ newState: NWListener.State) {
        switch newState {
        case .ready:
            port = listener?.port
            if case .connected = state {} else { state = .advertising }
        case .failed(let error), .waiting(let error):
            state = .failed(error.localizedDescription)
        default:
            break
        }
    }

    /// A newer connection replaces the current one (e.g. the Mac reconnecting after sleep).
    private func accept(_ connection: NWConnection, deviceName: String, library: some LinkLibrary) {
        session?.cancel()
        let channel = LinkChannel(connection)
        session = Task { [weak self] in
            await Self.serve(channel, deviceName: deviceName, library: library) { event in
                self?.handle(event)
            }
            await channel.cancel()
            guard !Task.isCancelled else { return }
            self?.transfer = nil
            if self?.listener != nil { self?.state = .advertising }
        }
    }

    enum Event {
        case hello(String)
        case transferBegan(Int)
        case fileSent
        case transferEnded
    }

    private func handle(_ event: Event) {
        switch event {
        case .hello(let clientName): state = .connected(clientName: clientName)
        case .transferBegan(let total): transfer = Transfer(sent: 0, total: total)
        case .fileSent: if let current = transfer { transfer = Transfer(sent: min(current.sent + 1, current.total), total: current.total) }
        case .transferEnded: transfer = nil
        }
    }

    private nonisolated static func serve(
        _ channel: LinkChannel,
        deviceName: String,
        library: some LinkLibrary,
        onEvent: @MainActor (Event) -> Void
    ) async {
        do {
            try await channel.start()
            while !Task.isCancelled {
                let (request, _) = try await channel.receive(LinkRequest.self)
                do {
                    try await respond(to: request, over: channel, deviceName: deviceName, library: library, onEvent: onEvent)
                } catch let error as LinkError {
                    throw error
                } catch {
                    try await channel.send(LinkResponse.failure(error.localizedDescription))
                }
            }
        } catch {
            // Connection closed or handshake failed (different Apple Account); wait for the next one.
        }
    }

    private nonisolated static func respond(
        to request: LinkRequest,
        over channel: LinkChannel,
        deviceName: String,
        library: some LinkLibrary,
        onEvent: @MainActor (Event) -> Void
    ) async throws {
        switch request {
        case .hello(let clientName, let version):
            guard version == linkProtocolVersion else {
                try await channel.send(LinkResponse.failure(LinkError.incompatibleVersion(version).localizedDescription))
                throw LinkError.incompatibleVersion(version)
            }
            await onEvent(.hello(clientName))
            try await channel.send(LinkResponse.hello(deviceName: deviceName, version: linkProtocolVersion))
        case .listMedia:
            try await channel.send(LinkResponse.media(try await library.mediaItems()))
        case .thumbnail(let id, let maxPixelSize):
            let data = try await library.thumbnail(for: id, maxPixelSize: maxPixelSize)
            try await channel.send(LinkResponse.thumbnail, body: data)
        case .download(let id):
            let file = try await library.exportFile(for: id)
            defer { try? FileManager.default.removeItem(at: file) }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let size = try handle.seekToEnd()
            try handle.seek(toOffset: 0)
            try await channel.send(LinkResponse.fileStart(name: file.lastPathComponent, size: Int64(size)))
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                try Task.checkCancellation()
                try await channel.send(LinkResponse.fileChunk, body: chunk)
            }
            try await channel.send(LinkResponse.fileEnd)
            await onEvent(.fileSent)
        case .beginTransfer(let itemCount):
            await onEvent(.transferBegan(itemCount))
            try await channel.send(LinkResponse.ok)
        case .endTransfer:
            await onEvent(.transferEnded)
            try await channel.send(LinkResponse.ok)
        }
    }
}
