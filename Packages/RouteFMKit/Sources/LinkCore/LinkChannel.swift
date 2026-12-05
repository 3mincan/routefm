import CryptoKit
import Foundation
import Network
import os

/// Network parameters shared by both ends: TLS with a pre-shared key derived from the pairing secret,
/// so only devices that read the same secret from iCloud can complete the handshake.
enum LinkParameters {
    static func make(secret: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let key = HMAC<SHA256>.authenticationCode(for: Data("routefm-link-psk".utf8), using: SymmetricKey(data: secret))
        let psk = Data(key).withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("routefm-link".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        let options = tls.securityProtocolOptions
        sec_protocol_options_add_pre_shared_key(options, psk as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)

        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }
}

/// Frames over one `NWConnection`. Callers must not interleave request/response pairs.
actor LinkChannel {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.redsoft.routefm.link")
    private var parser = LinkFrameParser()

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    /// Waits until the TLS handshake completes; throws if it fails (e.g. a different pairing secret).
    func start() async throws {
        let resumed = OSAllocatedUnfairLock(initialState: false)
        let connection = connection
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.stateUpdateHandler = { state in
                    let result: Result<Void, Error>?
                    switch state {
                    case .ready: result = .success(())
                    case .failed(let error), .waiting(let error): result = .failure(error)
                    case .cancelled: result = .failure(LinkError.closed)
                    default: result = nil
                    }
                    guard let result, resumed.withLock({ done in defer { done = true }; return !done }) else { return }
                    if case .failure = result { connection.cancel() }
                    continuation.resume(with: result)
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    func send(_ message: some Encodable & Sendable, body: Data = Data()) async throws {
        let data = try LinkFrame.encode(message, body: body)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    func receive<Message: Decodable>(_ type: Message.Type) async throws -> (Message, Data) {
        while true {
            if let frame = try parser.next() {
                return (try JSONDecoder.link.decode(Message.self, from: frame.header), frame.body)
            }
            parser.append(try await read())
        }
    }

    func cancel() {
        connection.cancel()
    }

    private func read() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(throwing: isComplete ? LinkError.closed : LinkError.malformedFrame)
                }
            }
        }
    }
}
