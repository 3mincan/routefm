import Foundation
import Testing
@testable import FileCore

@Suite struct SearchQueryTests {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func file(_ path: String, modified daysAgo: Double? = nil, folder: Bool = false) -> FileItem {
        let url = URL(filePath: NSHomeDirectory()).appending(path: path)
        return FileItem(
            url: url,
            name: url.lastPathComponent,
            isDirectory: folder,
            modificationDate: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) }
        )
    }

    @Test func everyWordMustMatchInAnyOrder() {
        let query = SearchQuery("invoice 2026")
        #expect(query.matches("2026 Invoice.pdf"))
        #expect(query.matches("Invoice-March-2026.pdf"))
        #expect(!query.matches("Invoice 2025.pdf"))
    }

    @Test func foldsCaseDiacriticsAndDotlessI() {
        #expect(SearchQuery("isik").matches("Işık.txt"))
        #expect(SearchQuery("ISIK").matches("ışık.txt"))
        #expect(SearchQuery("cafe").matches("Café.md"))
        #expect(SearchQuery("ışık").matches("isik.txt"))
    }

    @Test func typedWildcardsAreIgnored() {
        #expect(SearchQuery("*.pdf").words == [".pdf"])
        #expect(SearchQuery("*.pdf").matches("Report.pdf"))
        #expect(SearchQuery("* ?").isEmpty)
    }

    @Test func spotlightPatternWildcardsTheLettersItCannotFold() {
        #if os(macOS)
        #expect(SpotlightSearch.likePattern(for: "isik") == "*s*k*")
        #expect(SpotlightSearch.likePattern(for: "swift") == "*sw*ft*")
        #expect(SpotlightSearch.likePattern(for: "report") == "*report*")
        #endif
    }

    @Test func blankQueryMatchesEverything() {
        let query = SearchQuery("   ")
        #expect(query.isEmpty)
        #expect(query.matches("anything"))
    }

    @Test func wholeNameBeatsPrefixBeatsWordBeatsSubstring() {
        let query = SearchQuery("route")
        let items = [
            file("Documents/subroute.txt"),
            file("Documents/my-route-notes.txt"),
            file("Documents/RouteFM Notes.txt"),
            file("Documents/Route.pdf"),
        ]
        let names = query.ranked(items, now: now).map(\.name)
        #expect(names == ["Route.pdf", "RouteFM Notes.txt", "my-route-notes.txt", "subroute.txt"])
    }

    @Test func camelCaseCountsAsAWordStart() {
        let query = SearchQuery("route")
        let names = query.ranked([file("a/outroutes.txt"), file("a/myRoutes.txt")], now: now).map(\.name)
        #expect(names.first == "myRoutes.txt")
    }

    @Test func recentAndShallowItemsComeFirstAmongEqualMatches() {
        let query = SearchQuery("budget")
        let old = file("Documents/budget.xlsx", modified: 900)
        let recent = file("Documents/budget.numbers", modified: 1)
        let buried = file("Library/Application Support/App/budget.plist", modified: 1)
        let names = query.ranked([buried, old, recent], now: now).map(\.name)
        #expect(names == ["budget.numbers", "budget.xlsx", "budget.plist"])
    }

    @Test func rankedKeepsTheLimitAndDropsNonMatches() {
        let query = SearchQuery("a")
        let items = (0..<10).map { file("x/a\($0).txt") } + [file("x/zzz.txt")]
        let ranked = query.ranked(items, limit: 3, now: now)
        #expect(ranked.count == 3)
        #expect(!ranked.contains { $0.name == "zzz.txt" })
    }
}
