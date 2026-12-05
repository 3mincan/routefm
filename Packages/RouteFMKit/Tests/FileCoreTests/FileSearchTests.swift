import Foundation
import Testing
@testable import FileCore

@Suite struct FileSearchTests {
    let root: URL
    let attachment: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "FileSearchTests-\(UUID().uuidString)")
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root.appending(path: "sub/deep"), withIntermediateDirectories: true)
        try Data(count: 20).write(to: root.appending(path: "a.txt"))
        try Data(count: 2_500_000).write(to: root.appending(path: "big.bin"))
        try Data(count: 30).write(to: root.appending(path: "photo.png"))
        try Data(count: 10).write(to: root.appending(path: ".hidden.txt"))
        try Data(count: 40).write(to: root.appending(path: "sub/notes.md"))
        try Data(count: 50).write(to: root.appending(path: "sub/deep/report.pdf"))
        try Data(count: 60).write(to: root.appending(path: "archive.zip"))
        attachment = root.appending(path: "sub/old.txt")
        try Data(count: 70).write(to: attachment)
        // Forty days old, so the recent-date filters must skip it.
        try fileManager.setAttributes([.modificationDate: Date().addingTimeInterval(-40 * 86_400)], ofItemAtPath: attachment.path)
    }

    private func collect(_ query: String, _ filters: SearchFilters = SearchFilters()) async throws -> [String] {
        var names: [String] = []
        for try await batch in FileSearch().results(for: query, in: root, filters: filters) {
            names.append(contentsOf: batch.map(\.name))
        }
        return names.sorted()
    }

    @Test func findsMatchesInSubfolders() async throws {
        let names = try await collect("report")
        #expect(names == ["report.pdf"])
    }

    @Test func matchesIgnoringCaseAndDiacritics() async throws {
        let names = try await collect("A.TXT")
        #expect(names == ["a.txt"])
    }

    @Test func thisFolderOnly() async throws {
        var filters = SearchFilters()
        filters.searchesSubfolders = false
        let names = try await collect("", filters)
        // The folders in this folder are matches; what is inside them is not searched.
        #expect(names.contains("sub"))
        #expect(names.contains("deep") == false)
        #expect(names.contains("report.pdf") == false)
        #expect(try await collect("txt", filters).contains("old.txt") == false)
        #expect(try await collect("txt", filters).contains("a.txt"))
    }

    @Test func filtersByKind() async throws {
        var images = SearchFilters()
        images.kind = .images
        let imageNames = try await collect("", images)
        #expect(imageNames == ["photo.png"])

        var archives = SearchFilters()
        archives.kind = .archives
        let archiveNames = try await collect("", archives)
        #expect(archiveNames == ["archive.zip"])

        var folders = SearchFilters()
        folders.kind = .folders
        let folderNames = try await collect("", folders)
        // Names are last path components, so the nested folder is "deep".
        #expect(folderNames == ["deep", "sub"], "got \(folderNames)")
    }

    @Test func filtersBySize() async throws {
        var filters = SearchFilters()
        filters.kind = .any
        filters.size = .oneToHundredMegabytes
        let names = try await collect("", filters)
        #expect(names == ["big.bin"])
    }

    @Test func filtersByAge() async throws {
        var recent = SearchFilters()
        recent.age = .lastThirtyDays
        let recentNames = try await collect("txt", recent)
        // notes.md does not contain "txt"; old.txt is older than the window.
        #expect(recentNames == ["a.txt"])

        var any = SearchFilters()
        any.age = .any
        let allNames = try await collect("txt", any)
        #expect(allNames.contains("old.txt"))
    }

    @Test func hiddenFilesAreOptIn() async throws {
        let withoutHidden = try await collect("hidden")
        #expect(withoutHidden.isEmpty)

        var filters = SearchFilters()
        filters.includesHiddenFiles = true
        let withHidden = try await collect("hidden", filters)
        #expect(withHidden == [".hidden.txt"])
    }

    @Test func stopsAtTheLimit() async throws {
        var filters = SearchFilters()
        filters.limit = 2
        let names = try await collect("", filters)
        #expect(names.count == 2)
    }

    @Test func emptyQueryWithNoFiltersListsEverything() async throws {
        var filters = SearchFilters()
        filters.includesHiddenFiles = true
        let names = try await collect("", filters)
        // Every file and both folders, hidden file included.
        #expect(names.count == 10)
    }
}
