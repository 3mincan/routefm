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

    /// Streams matching items: one batch when Spotlight has gathered, more when the index changes.
    public func results(
        for query: String,
        in directory: URL?,
        filters: SearchFilters = SearchFilters()
    ) -> AsyncThrowingStream<[FileItem], Error> {
        stream(
            predicate: { NSPredicate(format: "kMDItemFSName LIKE[c] %@", "*\(query)*") },
            in: directory,
            filters: filters,
            newestFirst: false
        )
    }

    /// Finder's Recents: items changed in the last `days`, newest first.
    public func recent(in directory: URL? = nil, days: Int = 7, limit: Int = 200) -> AsyncThrowingStream<[FileItem], Error> {
        let start = Date().addingTimeInterval(-Double(days) * 86_400)
        return stream(
            predicate: { NSPredicate(format: "kMDItemFSContentChangeDate >= %@", start as NSDate) },
            in: directory,
            filters: SearchFilters(limit: limit),
            newestFirst: true
        )
    }

    /// - Parameter predicate: built on the main actor inside the task; `NSPredicate` is not `Sendable`.
    private func stream(
        predicate: @escaping @Sendable () -> NSPredicate,
        in directory: URL?,
        filters: SearchFilters,
        newestFirst: Bool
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
                    newestFirst: newestFirst,
                    continuation: continuation
                )
                handle.runner = runner
                runner.start()
            }
        }
    }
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
    private let newestFirst: Bool
    private let continuation: AsyncThrowingStream<[FileItem], Error>.Continuation
    private var observers: [NSObjectProtocol] = []
    private var ticker: Timer?
    private var lastPublished = -1
    private var isStopped = false

    init(
        predicate: NSPredicate,
        directory: URL?,
        filters: SearchFilters,
        newestFirst: Bool,
        continuation: AsyncThrowingStream<[FileItem], Error>.Continuation
    ) {
        self.filters = filters
        self.newestFirst = newestFirst
        self.continuation = continuation
        query.predicate = predicate
        query.searchScopes = [directory ?? URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)]
        // No sort descriptors on purpose: sorting makes Spotlight gather every match before it reports
        // anything, which leaves broad queries blank for seconds. Newest-first lists sort their batch.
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
        // Newest-first lists sort after reading, so they read a wider slice than they show.
        let scanLimit = newestFirst ? min(filters.limit * 5, 2_000) : filters.limit
        var items: [FileItem] = []
        items.reserveCapacity(min(query.resultCount, scanLimit))
        for position in 0..<query.resultCount where items.count < scanLimit {
            guard let metadata = query.result(at: position) as? NSMetadataItem,
                  let item = Self.item(from: metadata, filters: filters)
            else { continue }
            items.append(item)
        }
        query.enableUpdates()

        if isStopped {
            continuation.finish()
            return
        }
        if newestFirst {
            items.sort { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
            items = Array(items.prefix(filters.limit))
        }
        let count = items.count
        if !finished {
            // Nothing new since the last batch: do not make the UI re-sort the same list.
            guard count != lastPublished else { return }
            lastPublished = count
        }
        continuation.yield(items)
        // Done when Spotlight stopped gathering, or when the caller already has the number of results it
        // asked for: there is nothing left to wait for, so the query is stopped instead of kept running.
        if finished || (filters.limit > 0 && items.count >= filters.limit) {
            continuation.finish()
            stop()
        }
    }

    private static func item(from metadata: NSMetadataItem, filters: SearchFilters) -> FileItem? {
        guard let path = metadata.value(forAttribute: NSMetadataItemPathKey) as? String else { return nil }
        let url = URL(filePath: path)
        let name = metadata.value(forAttribute: NSMetadataItemFSNameKey) as? String ?? url.lastPathComponent
        let contentType = metadata.value(forAttribute: NSMetadataItemContentTypeKey) as? String
        let types = metadata.value(forAttribute: NSMetadataItemContentTypeTreeKey) as? [String] ?? []
        let isDirectory = types.contains("public.folder")
        let isHidden = name.hasPrefix(".")
        if !filters.includesHiddenFiles, isHidden { return nil }

        let item = FileItem(
            url: url,
            name: name,
            isDirectory: isDirectory,
            isHidden: isHidden,
            isPackage: types.contains("com.apple.application-bundle") || types.contains("com.apple.package"),
            size: (metadata.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber).map { Int64(truncating: $0) },
            modificationDate: metadata.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
            contentType: contentType,
            creationDate: metadata.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date
        )
        // Spotlight's predicate only knows the name or date; kind, size and hidden are checked here.
        guard filters.matches(item, since: filters.age.startDate(), sizeRange: filters.size.range) else { return nil }
        return item
    }
}
#endif
