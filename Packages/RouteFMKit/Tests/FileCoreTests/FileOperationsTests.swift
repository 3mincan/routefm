import Foundation
import Testing
@testable import FileCore

@Suite struct FileOperationsTests {
    let root: URL
    let trash: URL
    let operations: FileOperations

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "FileOperations-\(UUID().uuidString)")
        root = base.appending(path: "files")
        let trash = base.appending(path: "Trash")
        self.trash = trash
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

    @Test func trashAndUndo() async throws {
        let result = await operations.moveToTrash([root.appending(path: "photo.jpg"), root.appending(path: "sub")])
        #expect(result.failures.isEmpty)
        #expect(try names() == ["notes"])
        #expect(await operations.undo(result.undo).isEmpty)
        #expect(try names() == ["notes", "photo.jpg", "sub"])
    }

    @Test func duplicatesLikeFinder() async throws {
        _ = await operations.duplicate([root.appending(path: "photo.jpg")])
        _ = await operations.duplicate([root.appending(path: "photo.jpg"), root.appending(path: "notes")])
        #expect(try names() == ["notes", "notes copy", "photo copy 2.jpg", "photo copy.jpg", "photo.jpg", "sub"])
    }

    @Test func pastesKeepingBothAndMovesHere() async throws {
        let sub = root.appending(path: "sub")
        try Data("x".utf8).write(to: sub.appending(path: "photo.jpg"))
        let copied = await operations.copy([root.appending(path: "photo.jpg")], into: sub)
        #expect(copied.items.map(\.lastPathComponent) == ["photo 2.jpg"])
        #expect(await operations.copy([root.appending(path: "photo.jpg")], into: root).items.map(\.lastPathComponent) == ["photo copy.jpg"])

        let moved = await operations.move([root.appending(path: "notes"), sub], into: sub)
        #expect(moved.items.map(\.lastPathComponent) == ["notes"])
        #expect(moved.failures.count == 1) // a folder can't move into itself
        #expect(await operations.undo(moved.undo).isEmpty)
        #expect(try names().contains("notes"))

        #expect(await operations.undo(copied.undo).isEmpty)
        #expect(try names(sub) == ["photo.jpg"])
    }

    @Test func newFolderAndRename() async throws {
        let first = await operations.newFolder(in: root)
        let second = await operations.newFolder(in: root)
        #expect([first, second].flatMap(\.items).map(\.lastPathComponent) == ["untitled folder", "untitled folder 2"])

        let renamed = await operations.rename(root.appending(path: "photo.jpg"), to: "Beach.jpg")
        #expect(renamed.items.map(\.lastPathComponent) == ["Beach.jpg"])
        #expect(await operations.rename(root.appending(path: "notes"), to: "Beach.jpg").failures.count == 1)
        #expect(await operations.rename(root.appending(path: "notes"), to: "a/b").failures.count == 1)
        #expect(await operations.undo(renamed.undo).isEmpty)
        #expect(try names().contains("photo.jpg"))
    }
}

@Suite struct AppTrashTests {
    let root = URL.temporaryDirectory.appending(path: "AppTrashTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    @Test func usesItsOwnFolderWhereTheVolumeHasNoTrash() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "a.txt")
        try Data("a".utf8).write(to: file)
        let trash = AppTrash(folder: root.appending(path: "Trash", directoryHint: .isDirectory))

        let trashed = try trash.moveToTrash(file) { _ in throw CocoaError(.featureUnsupported) }

        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(trashed.lastPathComponent == "a.txt")
        #expect(trashed.path.hasPrefix(trash.folder.path))

        // Undo puts it back where it was.
        let operations = FileOperations(trash: { _ in throw CocoaError(.featureUnsupported) })
        _ = await operations.undo([.move(from: trashed, to: file)])
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func purgesOldItems() throws {
        let trash = AppTrash(folder: root.appending(path: "Trash", directoryHint: .isDirectory), retention: 60)
        let file = root.appending(path: "b.txt")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("b".utf8).write(to: file)
        let trashed = try trash.moveToTrash(file) { _ in throw CocoaError(.featureUnsupported) }

        trash.purge(now: .now)
        #expect(FileManager.default.fileExists(atPath: trashed.path))
        trash.purge(now: .now.addingTimeInterval(120))
        #expect(!FileManager.default.fileExists(atPath: trashed.deletingLastPathComponent().path))
    }
}
