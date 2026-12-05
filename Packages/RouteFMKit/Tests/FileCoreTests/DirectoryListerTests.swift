import Foundation
import Testing
@testable import FileCore

@Suite struct DirectoryListerTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "FileCoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "zeta"), withIntermediateDirectories: true)
        try Data(count: 10).write(to: root.appending(path: "b.txt"))
        try Data(count: 500).write(to: root.appending(path: "a10.txt"))
        try Data(count: 5).write(to: root.appending(path: "a2.txt"))
        try Data().write(to: root.appending(path: ".hidden"))
    }

    @Test func listsDirectoriesFirstWithNaturalNameOrder() async throws {
        let items = try await DirectoryLister().contents(of: root)
        #expect(items.map(\.name) == ["zeta", "a2.txt", "a10.txt", "b.txt"])
        #expect(items.first?.isDirectory == true)
        #expect(items.first?.size == nil)
    }

    @Test func hiddenFilesAreOptIn() async throws {
        let items = try await DirectoryLister().contents(of: root, options: .init(showsHiddenFiles: true))
        #expect(items.contains { $0.name == ".hidden" })
    }

    @Test func sortsBySizeDescending() async throws {
        let options = ListingOptions(sortKey: .size, ascending: false)
        let items = try await DirectoryLister().contents(of: root, options: options)
        #expect(items.map(\.name) == ["zeta", "a10.txt", "b.txt", "a2.txt"])
    }

    @Test func missingDirectoryThrows() async {
        await #expect(throws: (any Error).self) {
            try await DirectoryLister().contents(of: root.appending(path: "nope"))
        }
    }
}
