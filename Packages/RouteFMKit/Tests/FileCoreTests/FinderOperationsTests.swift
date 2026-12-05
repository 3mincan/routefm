import Foundation
import Testing
@testable import FileCore

@Suite struct FinderOperationsTests {
    let root: URL
    let operations: FileOperations

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "FinderOperations-\(UUID().uuidString)")
        root = base.appending(path: "files")
        let trash = base.appending(path: "Trash")
        try FileManager.default.createDirectory(at: root.appending(path: "sub"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: root.appending(path: "photo.jpg"))
        try Data("n".utf8).write(to: root.appending(path: "notes"))
        operations = FileOperations { url in
            let destination = trash.appending(path: "\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
    }

    private func names(_ folder: URL? = nil) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: (folder ?? root).path).sorted()
    }

    @Test func makesAliasesNamedLikeFinder() async throws {
        let photo = root.appending(path: "photo.jpg")
        let first = await operations.makeAlias([photo])
        let second = await operations.makeAlias([photo])
        #expect(first.failures.isEmpty && second.failures.isEmpty)
        #expect(first.items.map(\.lastPathComponent) == ["photo.jpg alias"])
        #expect(second.items.map(\.lastPathComponent) == ["photo.jpg alias 2"])
        let resolved = try URL(resolvingAliasFileAt: first.items[0])
        #expect(resolved.resolvingSymlinksInPath().path == photo.resolvingSymlinksInPath().path)
        #expect(await operations.undo(first.undo + second.undo).isEmpty)
        #expect(try names() == ["notes", "photo.jpg", "sub"])
    }

    @Test func newFolderWithSelectionAndUndo() async throws {
        let result = await operations.newFolder(with: [root.appending(path: "photo.jpg"), root.appending(path: "notes")])
        #expect(result.failures.isEmpty)
        let folder = try #require(result.items.first)
        #expect(try names() == [folder.lastPathComponent, "sub"])
        #expect(try names(folder) == ["notes", "photo.jpg"])
        #expect(await operations.undo(result.undo).isEmpty)
        #expect(try names() == ["notes", "photo.jpg", "sub"])
    }

    @Test func tagsAndUndo() async throws {
        let photo = root.appending(path: "photo.jpg")
        let added = await operations.setTag("Red", on: [photo], enabled: true)
        #expect(added.failures.isEmpty)
        #expect(try FileOperations.readTags(of: photo) == ["Red"])
        let removed = await operations.setTag("Red", on: [photo], enabled: false)
        #expect(try FileOperations.readTags(of: photo).isEmpty)
        #expect(await operations.undo(removed.undo).isEmpty)
        #expect(try FileOperations.readTags(of: photo) == ["Red"])
        #expect(await operations.undo(added.undo).isEmpty)
        #expect(try FileOperations.readTags(of: photo).isEmpty)
    }

    @Test func compressesOneOrSeveralItems() async throws {
        let single = await operations.compress([root.appending(path: "sub")])
        #expect(single.failures.isEmpty)
        #expect(single.items.map(\.lastPathComponent) == ["sub.zip"])
        let several = await operations.compress([root.appending(path: "photo.jpg"), root.appending(path: "notes")])
        #expect(several.failures.isEmpty)
        let archive = try #require(several.items.first)
        #expect(archive.pathExtension == "zip")
        #expect(try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int ?? 0 > 0)
        #expect(await operations.undo(single.undo + several.undo).isEmpty)
        #expect(try names() == ["notes", "photo.jpg", "sub"])
    }
}
