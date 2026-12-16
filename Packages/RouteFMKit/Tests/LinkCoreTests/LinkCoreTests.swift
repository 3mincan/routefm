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

        func revision() async -> Int { 42 }

        /// Where imported files are copied, so the test can read them back.
        static let imported = FileManager.default.temporaryDirectory.appending(path: "LinkImported-\(UUID().uuidString)")

        func importFile(at file: URL) async throws {
            guard file.pathExtension == "MOV" else { throw CocoaError(.fileWriteUnsupportedScheme) }
            try FileManager.default.createDirectory(at: Self.imported, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: Self.imported.appending(path: file.lastPathComponent))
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
        #expect(client.features == [.libraryRevision, .saveToPhotos])
        #expect(try await client.libraryRevision() == 42)

        let reports = Reports()
        let file = try await client.download("2", to: directory) { received, size in reports.values.append((received, size)) }
        #expect(file.lastPathComponent == "IMG_0002.MOV")
        let size = Int64(FakeLibrary.video.count)
        #expect(reports.values.first?.0 == 0)
        #expect(reports.values.last?.0 == size)
        #expect(reports.values.allSatisfy { $0.1 == size })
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

    @MainActor final class Reports {
        var values: [(Int64, Int64)] = []
    }

    @Test func cancellingADownloadClosesTheConnectionAndLeavesNoFile() async throws {
        let (server, endpoint) = try await startServer()
        defer { server.stop() }
        let client = try await LinkClient.connect(to: endpoint, secret: secret, clientName: "Test Mac")
        let directory = FileManager.default.temporaryDirectory.appending(path: "LinkCancel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let task = Task { @MainActor in
            try await client.download("2", to: directory) { received, _ in
                if received > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        await #expect(throws: (any Error).self) { try await client.mediaItems() }
    }

    @Test func sendsFilesToThePhone() async throws {
        let (server, endpoint) = try await startServer()
        defer { server.stop() }
        let client = try await LinkClient.connect(to: endpoint, secret: secret, clientName: "Test Mac")
        #expect(client.features.contains(.saveToPhotos))
        let directory = FileManager.default.temporaryDirectory.appending(path: "LinkUpload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: FakeLibrary.imported)
        }
        let video = directory.appending(path: "Clip.MOV")
        try FakeLibrary.video.write(to: video)
        let text = directory.appending(path: "Notes.txt")
        try Data("hello".utf8).write(to: text)

        try await client.beginTransfer(itemCount: 2, toPhone: true)
        #expect(server.transfer == LinkServer.Transfer(sent: 0, total: 2, isReceiving: true))
        let reports = Reports()
        try await client.upload(video) { sent, size in reports.values.append((sent, size)) }
        #expect(try Data(contentsOf: FakeLibrary.imported.appending(path: "Clip.MOV")) == FakeLibrary.video)
        #expect(reports.values.last?.0 == Int64(FakeLibrary.video.count))
        #expect(server.transfer?.sent == 1)

        // The phone refusing a file fails only that file.
        await #expect(throws: LinkError.self) { try await client.upload(text) }
        #expect(try await client.mediaItems().count == 2)
        try await client.endTransfer()
        await client.close()
    }

    @Test func readsAHelloWithoutFeaturesFromAnOlderPhone() throws {
        let old = #"{"hello":{"deviceName":"Old iPhone","version":2}}"#
        let response = try JSONDecoder.link.decode(LinkResponse.self, from: Data(old.utf8))
        #expect(response == .hello(deviceName: "Old iPhone", version: 2, features: nil))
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
