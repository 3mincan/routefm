import FileCore
import Foundation
import Testing
@testable import RemoteCore

/// A server kept in memory: paths like "/inbox/a.txt" map to file contents; folders are a set.
final class MemorySource: RemoteFileSource, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data]
    private var folders: Set<String>
    let rootPath = "/"

    init(files: [String: Data] = [:], folders: Set<String> = ["/"]) {
        self.files = files
        self.folders = folders
    }

    var snapshot: (files: [String: Data], folders: Set<String>) { lock.withLock { (files, folders) } }

    func list(_ path: String) async throws -> [RemoteItem] {
        lock.withLock {
            let children = { (all: [String]) in all.filter { RemotePath.parent(of: $0) == path } }
            return children(Array(files.keys)).map { RemoteItem(name: RemotePath.name(of: $0), path: $0, isDirectory: false) }
                + children(Array(folders)).filter { $0 != path }.map { RemoteItem(name: RemotePath.name(of: $0), path: $0, isDirectory: true) }
        }
    }

    func download(_ path: String, to local: URL) async throws {
        guard let data = lock.withLock({ files[path] }) else { throw RemoteError.notFound }
        try data.write(to: local)
    }

    func upload(_ local: URL, to path: String) async throws {
        let data = try Data(contentsOf: local)
        lock.withLock { files[path] = data }
    }

    func createDirectory(_ path: String) async throws {
        _ = lock.withLock { folders.insert(path) }
    }

    func delete(_ item: RemoteItem) async throws {
        lock.withLock {
            files = files.filter { !RouteTransfer.contains(folder: item.path, path: $0.key) }
            folders = folders.filter { !RouteTransfer.contains(folder: item.path, path: $0) }
        }
    }

    func rename(_ item: RemoteItem, to newPath: String) async throws {
        lock.withLock {
            if let data = files.removeValue(forKey: item.path) { files[newPath] = data }
            if folders.remove(item.path) != nil { folders.insert(newPath) }
        }
    }

    func disconnect() async {}
}

@Suite struct RouteTransferTests {
    let root: URL
    let transfer: RouteTransfer

    init() throws {
        root = URL.temporaryDirectory.appending(path: "RouteTransferTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let trash = root.appending(path: "Trash", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        transfer = RouteTransfer(operations: FileOperations { url in
            let target = trash.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        })
    }

    private func folder(_ name: String) throws -> URL {
        let url = root.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func uploadsKeepingBothOnNameClash() async throws {
        let local = try folder("Local")
        let file = local.appending(path: "a.txt")
        try Data("new".utf8).write(to: file)
        let server = MemorySource(files: ["/a.txt": Data("old".utf8)])

        let result = await transfer.run([.local(file)], to: .remote(server, server: UUID(), path: "/"), from: .local(local), mode: .copy)

        #expect(result.failures.isEmpty)
        #expect(result.names == ["a 2.txt"])
        #expect(server.snapshot.files["/a.txt"] == Data("old".utf8))
        #expect(server.snapshot.files["/a 2.txt"] == Data("new".utf8))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func movingToAServerTrashesTheOriginal() async throws {
        let local = try folder("Local")
        let file = local.appending(path: "b.txt")
        try Data("b".utf8).write(to: file)
        let server = MemorySource()

        let result = await transfer.run([.local(file)], to: .remote(server, server: UUID(), path: "/"), from: .local(local), mode: .move)

        #expect(result.failures.isEmpty)
        #expect(server.snapshot.files["/b.txt"] == Data("b".utf8))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func downloadsAndDeletesOnMove() async throws {
        let local = try folder("Downloads")
        try Data("mine".utf8).write(to: local.appending(path: "c.txt"))
        let server = MemorySource(files: ["/c.txt": Data("theirs".utf8)])
        let item = RemoteItem(name: "c.txt", path: "/c.txt", isDirectory: false)

        let result = await transfer.run([.remote(item)], to: .local(local), from: .remote(server, server: UUID(), path: "/"), mode: .move)

        #expect(result.failures.isEmpty)
        #expect(result.names == ["c 2.txt"])
        #expect(try Data(contentsOf: local.appending(path: "c.txt")) == Data("mine".utf8))
        #expect(try Data(contentsOf: local.appending(path: "c 2.txt")) == Data("theirs".utf8))
        #expect(server.snapshot.files.isEmpty)
    }

    @Test func movesWithinAServerByRenaming() async throws {
        let server = MemorySource(files: ["/inbox/d.txt": Data("d".utf8)], folders: ["/", "/inbox", "/archive"])
        let id = UUID()
        let item = RemoteItem(name: "d.txt", path: "/inbox/d.txt", isDirectory: false)

        let result = await transfer.run([.remote(item)], to: .remote(server, server: id, path: "/archive"),
                                        from: .remote(server, server: id, path: "/inbox"), mode: .move)

        #expect(result.failures.isEmpty)
        #expect(server.snapshot.files == ["/archive/d.txt": Data("d".utf8)])
    }

    @Test func copiesBetweenServers() async throws {
        let from = MemorySource(files: ["/e.txt": Data("e".utf8)])
        let to = MemorySource()
        let item = RemoteItem(name: "e.txt", path: "/e.txt", isDirectory: false)

        let result = await transfer.run([.remote(item)], to: .remote(to, server: UUID(), path: "/"),
                                        from: .remote(from, server: UUID(), path: "/"), mode: .copy)

        #expect(result.failures.isEmpty)
        #expect(to.snapshot.files["/e.txt"] == Data("e".utf8))
        #expect(from.snapshot.files["/e.txt"] == Data("e".utf8))
    }

    @Test func refusesToMoveAFolderIntoItself() async throws {
        let server = MemorySource(folders: ["/", "/a", "/a/b"])
        let id = UUID()
        let item = RemoteItem(name: "a", path: "/a", isDirectory: true)

        let result = await transfer.run([.remote(item)], to: .remote(server, server: id, path: "/a/b"),
                                        from: .remote(server, server: id, path: "/"), mode: .move)

        #expect(result.failures.count == 1)
        #expect(server.snapshot.folders.contains("/a"))
    }

    @Test func movesLocallyWithUndo() async throws {
        let from = try folder("From"), to = try folder("To")
        let file = from.appending(path: "f.txt")
        try Data("f".utf8).write(to: file)

        let result = await transfer.run([.local(file)], to: .local(to), from: .local(from), mode: .move)

        #expect(result.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: to.appending(path: "f.txt").path))
        #expect(!result.undo.isEmpty)
    }

    @Test func numbersClashingNames() {
        #expect(RouteTransfer.uniqueName("a.txt", existing: []) == "a.txt")
        #expect(RouteTransfer.uniqueName("a.txt", existing: ["a.txt", "a 2.txt"]) == "a 3.txt")
        #expect(RouteTransfer.uniqueName("Photos", existing: ["Photos"]) == "Photos 2")
    }
}
