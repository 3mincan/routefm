import Foundation
import Testing
@testable import FileCore

@Suite struct DirectoryWatcherTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "DirectoryWatcher-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Waits for the first change, failing after two seconds.
    private func firstChange(_ stream: AsyncStream<Void>) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var iterator = stream.makeAsyncIterator()
                return await iterator.next() != nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
    }

    @Test func reportsAFileAddedFromOutside() async throws {
        let stream = DirectoryWatcher.changes(of: folder)
        try Data("x".utf8).write(to: folder.appending(path: "new.txt"))
        #expect(await firstChange(stream))
    }

    @Test func reportsARemovedFile() async throws {
        let file = folder.appending(path: "old.txt")
        try Data("x".utf8).write(to: file)
        let stream = DirectoryWatcher.changes(of: folder)
        try FileManager.default.removeItem(at: file)
        #expect(await firstChange(stream))
    }

    @Test func finishesForAFolderThatCannotBeOpened() async {
        var iterator = DirectoryWatcher.changes(of: folder.appending(path: "missing")).makeAsyncIterator()
        #expect(await iterator.next() == nil)
    }
}
