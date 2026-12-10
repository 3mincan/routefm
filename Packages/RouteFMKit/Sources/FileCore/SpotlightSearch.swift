#if os(macOS)
import Foundation

/// Searches the system's Spotlight index through `NSMetadataQuery`: the same index Finder searches,
/// so results are complete, current and ready in a few hundred milliseconds with no walk of our own.
/// The index also keeps results live while the search is open.
public struct SpotlightSearch: Sendable {
    public init() {}

    /// False when this Mac has no Spotlight index (indexing turned off); callers then fall back to
    /// `FileSearch` or `FileSearchIndex`.
    public static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: "/.Spotlight-V100")
    }

    /// Streams matching items, best match first: a batch on each tick while Spotlight gathers, and a
    /// last one when it is done.
    ///
    /// Spotlight only narrows the candidates (every word somewhere in the name); `SearchQuery` decides
    /// the final match and the order. Spotlight returns matches in no useful order, so all of them are
    /// read and ranked rather than the first `filters.limit`, which would drop the best ones.
    public func results(
        for query: String,
        in directory: URL?,
        filters: SearchFilters = SearchFilters()
    ) -> AsyncThrowingStream<[FileItem], Error> {
        let query = SearchQuery(query)
        let patterns = query.words.map(Self.likePattern(for:))
        return stream(
            predicate: {
                let parts = patterns.map { NSPredicate(format: "kMDItemFSName LIKE[cd] %@", $0) }
                return parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
            },
            in: directory,
            filters: filters,
            ranking: .relevance(query)
        )
    }

    /// `*word*`, with every i or ı turned into a wildcard: Spotlight's diacritic folding does not join
    /// the Turkish dotless ı and i, and it has no one-letter wildcard, so `isik` asks for `*s*k*` and
    /// `SearchQuery` checks the real letters afterwards.
    static func likePattern(for word: String) -> String {
        var pattern = "*"
        for character in word {
            switch character {
            case "i", "ı", "I", "İ", "*", "?", "\\":
                if !pattern.hasSuffix("*") { pattern.append("*") }
            default:
                pattern.append(character)
            }
        }
        if !pattern.hasSuffix("*") { pattern.append("*") }
        return pattern
    }

    /// Finder's Recents: items changed in the last `days`, newest first.
    public func recent(in directory: URL? = nil, days: Int = 7, limit: Int = 200) -> AsyncThrowingStream<[FileItem], Error> {
        let start = Date().addingTimeInterval(-Double(days) * 86_400)
        return stream(
            predicate: { NSPredicate(format: "kMDItemFSContentChangeDate >= %@", start as NSDate) },
            in: directory,
            filters: SearchFilters(limit: limit),
            ranking: .newestFirst
        )
    }

    /// - Parameter predicate: built on the main actor inside the task; `NSPredicate` is not `Sendable`.
    private func stream(
        predicate: @escaping @Sendable () -> NSPredicate,
        in directory: URL?,
        filters: SearchFilters,
        ranking: SpotlightRanking
    ) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            // The query lives on the main actor; the stream only hands over a handle to stop it.
            let handle = RunnerHandle()
            continuation.onTermination = { _ in
                Task { @MainActor in
                    handle.runner?.stop()
                    handle.runner = nil
                }
            }
            Task { @MainActor in
                let runner = SpotlightQueryRunner(
                    predicate: predicate(),
                    directory: directory,
                    filters: filters,
                    ranking: ranking,
                    continuation: continuation
                )
                handle.runner = runner
                runner.start()
            }
        }
    }
}

/// How a query orders what it publishes.
enum SpotlightRanking: Sendable {
    /// Best match for the typed text first.
    case relevance(SearchQuery)
    /// Most recently changed first (Recents).
    case newestFirst
}

/// Holds the running query so the stream's termination handler can stop it without touching the query
/// from a nonisolated context.
@MainActor
private final class RunnerHandle {
    var runner: SpotlightQueryRunner?
}

/// One running query. `NSMetadataQuery` needs the main run loop, so it lives on the main actor and
/// hands batches to the stream.
@MainActor
private final class SpotlightQueryRunner {
    private let query = NSMetadataQuery()
    private let filters: SearchFilters
    private let ranking: SpotlightRanking
    private let continuation: AsyncThrowingStream<[FileItem], Error>.Continuation
    private var observers: [NSObjectProtocol] = []
    private var ticker: Timer?
    private var lastPublished = -1
    private var isStopped = false
    /// Each result read once, by path: reading attributes is the slow part, and every tick re-reads
    /// the growing result set. Nil marks a result the filters or the query rejected.
    private var cache: [String: (item: FileItem, score: Double)?] = [:]
    private let now = Date()

    /// The most results read and ranked; a one-letter query can match a large part of the disk, and
    /// past this many the best matches are already among them.
    private static let relevanceScanLimit = 20_000

    init(
        predicate: NSPredicate,
        directory: URL?,
        filters: SearchFilters,
        ranking: SpotlightRanking,
        continuation: AsyncThrowingStream<[FileItem], Error>.Continuation
    ) {
        self.filters = filters
        self.ranking = ranking
        self.continuation = continuation
        query.predicate = predicate
        query.searchScopes = [directory ?? URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)]
        query.valueListAttributes = Self.attributes
        // No sort descriptors on purpose: sorting makes Spotlight gather every match before it reports
        // anything, which leaves broad queries blank for seconds. Results are ranked here instead.
        query.notificationBatchingInterval = 0.2
    }

    func start() {
        let center = NotificationCenter.default
        // Gathering finished: the first answer. Later notifications are Spotlight's live updates.
        observers.append(center.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish(finished: true) }
        })
        observers.append(center.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish(finished: false) }
        })
        // Spotlight can stay quiet for a long time on a broad query, so the growing result set is also
        // read on a short tick: results appear while gathering instead of after it.
        let ticker = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish(finished: false) }
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
        query.start()
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        ticker?.invalidate()
        ticker = nil
        query.stop()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    private func publish(finished: Bool) {
        guard !isStopped else { return }
        query.disableUpdates()
        let resultCount = query.resultCount
        if !finished, resultCount == lastPublished {
            // Nothing new since the last batch: do not make the UI redraw the same list.
            query.enableUpdates()
            return
        }
        lastPublished = resultCount
        let scanLimit = switch ranking {
        case .relevance: Self.relevanceScanLimit
        // Newest-first lists sort after reading, so they read a wider slice than they show.
        case .newestFirst: min(filters.limit * 5, 2_000)
        }
        var scored: [(item: FileItem, score: Double)] = []
        scored.reserveCapacity(min(resultCount, scanLimit))
        for position in 0..<min(resultCount, scanLimit) {
            guard let metadata = query.result(at: position) as? NSMetadataItem,
                  let path = metadata.value(forAttribute: NSMetadataItemPathKey) as? String
            else { continue }
            let entry: (item: FileItem, score: Double)?
            if let cached = cache[path] {
                entry = cached
            } else {
                entry = item(at: position, path: path).flatMap { item in
                    switch ranking {
                    case .relevance(let searchQuery):
                        searchQuery.score(item, now: now).map { (item, $0) }
                    case .newestFirst:
                        (item, item.modificationDate?.timeIntervalSinceReferenceDate ?? 0)
                    }
                }
                cache[path] = .some(entry)
            }
            if let entry { scored.append(entry) }
        }
        query.enableUpdates()

        if isStopped {
            continuation.finish()
            return
        }
        continuation.yield(SearchQuery.ordered(scored, limit: filters.limit))
        // Done when Spotlight stopped gathering, or when it already holds more than will ever be read:
        // there is nothing left to wait for, so the query is stopped instead of kept running.
        if finished || resultCount >= scanLimit {
            continuation.finish()
            stop()
        }
    }

    /// Builds the result at `position` from the query's value lists. Reading attributes off each
    /// `NSMetadataItem` costs a round trip to Spotlight per value (seconds for a few thousand results);
    /// value lists arrive with the results.
    private func item(at position: Int, path: String) -> FileItem? {
        let url = URL(filePath: path)
        let name = url.lastPathComponent
        let isHidden = name.hasPrefix(".")
        if !filters.includesHiddenFiles, isHidden { return nil }
        let types = value(NSMetadataItemContentTypeTreeKey, at: position) as? [String] ?? []

        let item = FileItem(
            url: url,
            name: name,
            isDirectory: types.contains("public.folder"),
            isHidden: isHidden,
            isPackage: types.contains("com.apple.application-bundle") || types.contains("com.apple.package"),
            size: (value(NSMetadataItemFSSizeKey, at: position) as? NSNumber).map { Int64(truncating: $0) },
            modificationDate: value(NSMetadataItemFSContentChangeDateKey, at: position) as? Date,
            contentType: value(NSMetadataItemContentTypeKey, at: position) as? String,
            creationDate: value(NSMetadataItemFSCreationDateKey, at: position) as? Date
        )
        // Spotlight's predicate only knows the name or date; kind, size and hidden are checked here.
        guard filters.matches(item, since: filters.age.startDate(), sizeRange: filters.size.range) else { return nil }
        return item
    }

    private func value(_ attribute: String, at position: Int) -> Any? {
        query.value(ofAttribute: attribute, forResultAt: position)
    }

    /// Read through value lists, so every result's values come in bulk with the result set.
    static let attributes = [
        NSMetadataItemContentTypeKey, NSMetadataItemContentTypeTreeKey, NSMetadataItemFSSizeKey,
        NSMetadataItemFSContentChangeDateKey, NSMetadataItemFSCreationDateKey,
    ]
}
#endif
