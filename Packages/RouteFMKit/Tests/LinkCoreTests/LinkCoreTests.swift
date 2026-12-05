import Foundation
import Network
import Testing
@testable import LinkCore

@Suite struct LinkFrameTests {
    @Test func parsesFramesSplitAcrossReads() throws {
        let first = try LinkFrame.encode(LinkRequest.thumbnail(id: "a", maxPixelSize: 64))
        let second = try LinkFrame.encode(LinkResponse.fileChunk, body: Data([1, 2, 3]))
        let stream = first + second

        var parser = LinkFrameParser()
        var frames: [(header: Data, body: Data)] = []
        for byte in stream {
            parser.append(Data([byte]))
            while let frame = try parser.next() { frames.append(frame) }
        }
        #expect(frames.count == 2)
        #expect(try JSONDecoder.link.decode(LinkRequest.self, from: frames[0].header) == .thumbnail(id: "a", maxPixelSize: 64))
        #expect(try JSONDecoder.link.decode(LinkResponse.self, from: frames[1].header) == .fileChunk)
        #expect(frames[1].body == Data([1, 2, 3]))
    }

    @Test func rejectsOversizedFrames() {
        var parser = LinkFrameParser()
        parser.append(Data([0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0]))
        #expect(throws: LinkError.malformedFrame) { try parser.next() }
    }

    @Test func numbersDuplicateFileNames() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "LinkNames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(LinkClient.availableURL(for: "IMG_1.HEIC", in: directory).lastPathComponent == "IMG_1.HEIC")
        try Data().write(to: directory.appending(path: "IMG_1.HEIC"))
        try Data().write(to: directory.appending(path: "IMG_1 2.HEIC"))
        #expect(LinkClient.availableURL(for: "IMG_1.HEIC", in: directory).lastPathComponent == "IMG_1 3.HEIC")
    }
}

/// End to end over localhost: TLS-PSK handshake, listing, thumbnails and chunked downloads.
@MainActor
@Suite(.serialized) struct LinkSessionTests {
    struct FakeLibrary: LinkLibrary {
        static let video = Data((0 ..< 2_500_000).map { UInt8($0 % 251) })

        func mediaItems() async throws -> [LinkMediaItem] {
            [
                LinkMediaItem(id: "1", name: "IMG_0001.HEIC", typeIdentifier: "public.heic", creationDate: Date(timeIntervalSince1970: 1_000)),
                LinkMediaItem(id: "2", name: "IMG_0002.MOV", typeIdentifier: "com.apple.quicktime-movie", creationDate: nil, duration: 12),
            ]
        }

        func thumbnail(for id: String, maxPixelSize: Int) async throws -> Data {
            Data("thumb-\(id)-\(maxPixelSize)".utf8)
        }

        func exportFile(for id: String) async throws -> URL {
            guard id == "2" else { throw CocoaError(.fileNoSuchFile) }
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/IMG_0002.MOV")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.video.write(to: url)
            return url
        }
    }

    let secret = Data(repeating: 7, count: 32)

    private func startServer() async throws -> (LinkServer, NWEndpoint) {
        let server = LinkServer()
        try server.start(secret: secret, deviceName: "Test iPhone", library: FakeLibrary(), advertise: false)
        for _ in 0 ..< 200 where server.port == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let port = try #require(server.port)
        return (server, .hostPort(host: "127.0.0.1", port: port))
    }

    @Test func servesMediaThumbnailsAndFiles() async throws {
        let (server, endpoint) = try await startServer()
        defer { server.stop() }

        let client = try await LinkClient.connect(to: endpoint, secret: secret, clientName: "Test Mac")
        #expect(client.deviceName == "Test iPhone")
        #expect(server.state == .connected(clientName: "Test Mac"))

        let items = try await client.mediaItems()
        #expect(items.map(\.name) == ["IMG_0001.HEIC", "IMG_0002.MOV"])
        #expect(items[0].creationDate == Date(timeIntervalSince1970: 1_000))

        // Concurrent calls must not interleave on the wire.
        async let a = client.thumbnail(for: "1", maxPixelSize: 64)
        async let b = client.thumbnail(for: "2", maxPixelSize: 128)
        #expect(try await String(decoding: a, as: UTF8.self) == "thumb-1-64")
        #expect(try await String(decoding: b, as: UTF8.self) == "thumb-2-128")

        let directory = FileManager.default.temporaryDirectory.appending(path: "LinkDownload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try await client.download("2", to: directory)
        #expect(file.lastPathComponent == "IMG_0002.MOV")
        #expect(try Data(contentsOf: file) == FakeLibrary.video)
        let again = try await client.download("2", to: directory)
        #expect(again.lastPathComponent == "IMG_0002 2.MOV")

        // An announced transfer counts the files sent and ends cleanly.
        var updates: [LinkServer.Transfer?] = []
        server.onTransferChange = { updates.append($0) }
        try await client.beginTransfer(itemCount: 2)
        _ = try await client.download("2", to: directory, overwrite: true)
        #expect(server.transfer == LinkServer.Transfer(sent: 1, total: 2))
        try await client.endTransfer()
        #expect(server.transfer == nil)
        #expect(updates == [.init(sent: 0, total: 2), .init(sent: 1, total: 2), nil])

        await #expect(throws: LinkError.self) { try await client.download("1", to: directory) }
        // The session survives a failed request.
        #expect(try await client.mediaItems().count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == ["IMG_0002 2.MOV", "IMG_0002.MOV"])
        await client.close()
    }

    @Test func refusesAMacWithADifferentSecret() async throws {
        let (server, endpoint) = try await startServer()
        defer { server.stop() }
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.connect(to: endpoint, secret: Data(repeating: 9, count: 32), clientName: "Stranger")
        }
        #expect(server.state == .advertising)
    }
}
