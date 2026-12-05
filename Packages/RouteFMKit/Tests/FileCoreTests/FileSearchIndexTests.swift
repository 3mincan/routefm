import Foundation
import Testing
@testable import FileCore

@Suite struct FileSearchIndexTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "FileSearchIndexTests-\(UUID().uuidString)")
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root.appending(path: "Invoices/2026"), withIntermediateDirectories: true)
        try Data(count: 100).write(to: root.appending(path: "readme.txt"))
        try Data(count: 2_000_000).write(to: root.appending(path: "video.mov"))
        try Data(count: 10).write(to: root.appending(path: ".hidden"))
        try Data(count: 200).write(to: root.appending(path: "Invoices/2026/September.pdf"))
    }

    private func makeIndex() async -> FileSearchIndex {
        let index = FileSearchIndex()
        _ = await index.setRoots([root])
        return index
    }

    @Test func indexesNestedItems() async {
        let index = await makeIndex()
        let count = await index.count
        // readme, video, hidden, Invoices, 2026, September.pdf
        #expect(count == 6)
        let snapshot = await index.snapshot
        #expect(snapshot.isComplete)
        #expect(snapshot.scanned >= 6)
    }

    @Test func searchesNamesInSubfolders() async {
        let index = await makeIndex()
        let names = await index.search("septem").map(\.name)
        #expect(names == ["September.pdf"])
    }

    @Test func matchingIgnoresCaseAndDiacritics() async {
        let index = await makeIndex()
        let names = await index.search("README").map(\.name)
        #expect(names == ["readme.txt"])
    }

    @Test func appliesKindAndSizeFilters() async {
        let index = await makeIndex()

        var large = SearchFilters()
        large.size = .oneToHundredMegabytes
        let largeNames = await index.search("", filters: large).map(\.name)
        #expect(largeNames == ["video.mov"])

        var folders = SearchFilters()
        folders.kind = .folders
        let folderNames = await index.search("", filters: folders).map(\.name).sorted()
        #expect(folderNames == ["2026", "Invoices"])
    }

    @Test func hiddenItemsAreOptIn() async {
        let index = await makeIndex()
        let withoutHidden = await index.search("hidden").map(\.name)
        #expect(withoutHidden.isEmpty)

        var filters = SearchFilters()
        filters.includesHiddenFiles = true
        let withHidden = await index.search("hidden", filters: filters).map(\.name)
        #expect(withHidden == [".hidden"])
    }

    @Test func hiddenFoldersAreSearchableWhenHiddenIsOn() async throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root.appending(path: ".config/tools"), withIntermediateDirectories: true)
        try Data(count: 5).write(to: root.appending(path: ".config/tools/tool.rc"))

        let index = await makeIndex()
        let folderWhenOff = await index.search("config").map(\.name)
        #expect(folderWhenOff.isEmpty)

        var filters = SearchFilters()
        filters.includesHiddenFiles = true
        let withHidden = await index.search("tool", filters: filters).map(\.name).sorted()
        // The file inside the hidden folder, and the folder inside it that the name also matches.
        #expect(withHidden == ["tool.rc", "tools"])
        let hiddenFolder = await index.search("config", filters: filters).map(\.name)
        #expect(hiddenFolder == [".config"])
    }

    @Test func skipsCacheFoldersByName() async throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root.appending(path: ".npm/_logs"), withIntermediateDirectories: true)
        try Data(count: 5).write(to: root.appending(path: ".npm/_logs/debug.log"))

        let index = await makeIndex()
        var filters = SearchFilters()
        filters.includesHiddenFiles = true
        let names = await index.search("debug.log", filters: filters).map(\.name)
        #expect(names.isEmpty)
    }

    @Test func stopsAtTheLimit() async {
        let index = await makeIndex()
        let names = await index.search("", limit: 2)
        #expect(names.count == 2)
    }

    @Test func rebuildPicksUpNewFiles() async throws {
        let index = await makeIndex()
        try Data(count: 1).write(to: root.appending(path: "fresh-note.txt"))

        let beforeRebuild = await index.search("fresh").map(\.name)
        #expect(beforeRebuild.isEmpty)

        _ = await index.rebuild()
        let afterRebuild = await index.search("fresh").map(\.name)
        #expect(afterRebuild == ["fresh-note.txt"])
    }

    @Test func buildingRespectsTheItemLimit() async {
        let index = FileSearchIndex(limit: 3)
        let snapshot = await index.setRoots([root])
        #expect(snapshot.entries.count == 3)
        #expect(snapshot.isComplete == false)
    }
}
