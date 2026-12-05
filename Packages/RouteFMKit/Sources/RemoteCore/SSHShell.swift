import Citadel
import Foundation
import NIOCore
import NIOSSH

/// An interactive login shell over SSH with a pseudo-terminal: what a terminal view shows and types into.
///
/// RouteFM uses it for the "This Mac" terminal: connecting to the Mac's own SSH server (Remote Login)
/// runs the user's shell outside the app sandbox, where git, Homebrew and shell plug-ins work.
public final class SSHShell: Sendable {
    public struct Size: Sendable, Equatable {
        public var columns: Int
        public var rows: Int

        public init(columns: Int, rows: Int) {
            self.columns = columns
            self.rows = rows
        }
    }

    /// The host key the server presented (to pin on first connect).
    public let hostKey: String
    private let writer: WriterBox
    private let task: Task<Void, Never>
    private nonisolated(unsafe) let client: SSHClient

    private init(client: SSHClient, hostKey: String, writer: WriterBox, task: Task<Void, Never>) {
        self.client = client
        self.hostKey = hostKey
        self.writer = writer
        self.task = task
    }

    /// Connects, opens a shell, and streams its output to `onOutput` until it ends (`onExit`, with the
    /// error if the connection failed). Returns once the shell is ready for input.
    public static func open(
        _ connection: RemoteConnection,
        secret: RemoteSecret,
        size: Size,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable ((any Error)?) -> Void
    ) async throws -> SSHShell {
        let (connected, hostKey) = try await SSHConnector.connect(connection, secret: secret)
        // `SSHClient` isn't `Sendable`; the task below is its only user apart from `close()`.
        nonisolated(unsafe) let client = connected
        let writer = WriterBox()
        let request = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true,
            term: "xterm-256color",
            terminalCharacterWidth: size.columns,
            terminalRowHeight: size.rows,
            terminalPixelWidth: 0,
            terminalPixelHeight: 0,
            terminalModes: SSHTerminalModes([:])
        )
        let ready = AsyncStream<Result<Void, any Error>>.makeStream()
        let task = Task {
            do {
                try await client.withPTY(request) { inbound, outbound in
                    writer.set(outbound)
                    ready.continuation.yield(.success(()))
                    for try await output in inbound {
                        switch output {
                        case .stdout(let buffer), .stderr(let buffer):
                            onOutput(Array(buffer.readableBytesView))
                        }
                    }
                }
                ready.continuation.yield(.success(()))
                onExit(nil)
            } catch {
                ready.continuation.yield(.failure(error))
                onExit(error is SSHClient.CommandFailed ? nil : error)
            }
            try? await client.close()
        }
        for await result in ready.stream {
            try result.get()
            break
        }
        return SSHShell(client: client, hostKey: hostKey, writer: writer, task: task)
    }

    public func write(_ bytes: [UInt8]) async {
        guard let outbound = writer.get() else { return }
        try? await outbound.write(ByteBuffer(bytes: bytes))
    }

    public func resize(_ size: Size) async {
        try? await writer.get()?.changeSize(cols: size.columns, rows: size.rows, pixelWidth: 0, pixelHeight: 0)
    }

    public func close() {
        task.cancel()
        let client = client
        Task { try? await client.close() }
    }
}

/// Holds the PTY's input writer once the shell is open.
private final class WriterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var writer: TTYStdinWriter?

    func set(_ writer: TTYStdinWriter) { lock.withLock { self.writer = writer } }
    func get() -> TTYStdinWriter? { lock.withLock { writer } }
}
