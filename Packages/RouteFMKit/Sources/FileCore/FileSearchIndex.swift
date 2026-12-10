import Foundation

/// An in-memory index of the items under one or more roots, so typing in a search field is a memory
/// scan instead of a disk walk: the Everything-style behaviour, without touching the disk per keystroke.
///
/// The walk publishes in batches as it runs, so the first results appear while the rest of the disk is
/// still being read, and queries never block on a build. Cache and build folders are skipped, and each
/// name is folded once at walk time, so a query is a plain substring scan over prepared text.
public actor FileSearchIndex {
    public struct Snapshot: Sendable {
        public var entries: [FileItem]
        /// False when the walk stopped at `limit` or was cancelled.
        public var isComplete: Bool
        public var builtAt: Date
        /// Items the walk looked at, including ones it could not read.
        public var scanned: Int

        static let empty = Snapshot(entries: [], isComplete: false, builtAt: .distantPast, scanned: 0)
    }

    public private(set) var isBuilding = false
    public private(set) var roots: [URL] = []

    /// Readable at any time; a build publishes into it batch by batch.
    public var snapshot: Snapshot {
        Snapshot(entries: entries, isComplete: isComplete, builtAt: builtAt, scanned: scanned)
    }

    public var count: Int { entries.count }

    /// Stops collecting after this many items; the home folder without its caches fits under it.
    private let limit: Int

    private var entries: [FileItem] = []
    /// `name` folded once for case-, diacritic- and width-insensitive matching.
    private var foldedNames: [String] = []
    private var scanned = 0
    private var isComplete = false
    private var builtAt = Date.distantPast
    /// A rebuild keeps the previous entries searchable until its own first batch arrives.
    private var awaitingFirstBatch = false

    private var buildTask: Task<Void, Never>?

    public init(limit: Int = 300_000) {
        self.limit = limit
    }

    /// Replaces the roots and rebuilds. The previous snapshot stays searchable until the new one starts
    /// publishing.
    public func setRoots(_ roots: [URL]) async -> Snapshot {
        self.roots = roots
        return await rebuild()
    }

    public func rebuild() async -> Snapshot {
        buildTask?.cancel()
        let roots = roots
        let limit = limit
        isBuilding = true
        awaitingFirstBatch = true
        scanned = 0
        isComplete = false
        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await Self.walk(roots: roots, limit: limit) { batch, scanned, complete in
                await self.receive(batch, scanned: scanned, complete: complete)
            }
        }
        buildTask = task
        await task.value
        isBuilding = false
        builtAt = Date()
        return snapshot
    }

    /// Rebuilds a snapshot that has gone stale, so files created since launch start matching.
    /// The current entries stay searchable until the new walk publishes its first batch.
    public func refreshIfNeeded(maxAge: TimeInterval = 900) async {
        guard !isBuilding, Date().timeIntervalSince(builtAt) >= maxAge else { return }
        _ = await rebuild()
    }

    /// True when `url` lives under one of the roots, so this index can answer for it.
    public func isCovered(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return roots.contains { root in
            let rootPath = root.standardizedFileURL.path
            return path == rootPath || path.hasPrefix(Self.prefix(of: root))
        }
    }

    /// Matches the published entries, best match first; nothing here touches the disk. `within` keeps
    /// only items under that folder, so one index answers both a folder-scoped and an everywhere search.
    public func search(
        _ query: String,
        filters: SearchFilters = SearchFilters(),
        within root: URL? = nil,
        limit: Int = 2_000
    ) -> [FileItem] {
        let query = SearchQuery(query)
        let since = filters.age.startDate()
        let sizeRange = filters.size.range
        let rootPrefix = root.map(Self.prefix(of:))
        let now = Date()
        // A short query can match most of the disk; past this many matches the best ones are already in.
        let gatherLimit = query.isEmpty ? limit : max(limit * 10, 20_000)
        var scored: [(item: FileItem, score: Double)] = []
        scored.reserveCapacity(min(gatherLimit, 256))

        for position in entries.indices {
            let item = entries[position]
            if let rootPrefix, !item.url.path.hasPrefix(rootPrefix) { continue }
            if !filters.includesHiddenFiles, item.isHidden { continue }
            guard filters.matches(item, since: since, sizeRange: sizeRange) else { continue }
            if query.isEmpty {
                scored.append((item, 0))
            } else if let score = query.score(item, folded: foldedNames[position], now: now) {
                scored.append((item, score))
            }
            if scored.count >= gatherLimit { break }
        }
        // A blank query lists in walk order; anything typed comes back best match first.
        return query.isEmpty ? scored.prefix(limit).map(\.item) : SearchQuery.ordered(scored, limit: limit)
    }

    // MARK: Building

    private func receive(
        _ batch: [(item: FileItem, folded: String)],
        scanned: Int,
        complete: Bool
    ) {
        if awaitingFirstBatch {
            entries.removeAll(keepingCapacity: true)
            foldedNames.removeAll(keepingCapacity: true)
            awaitingFirstBatch = false
        }
        entries.append(contentsOf: batch.lazy.map(\.item))
        foldedNames.append(contentsOf: batch.lazy.map(\.folded))
        self.scanned = scanned
        isComplete = complete
        builtAt = Date()
    }

    private static func walk(
        roots: [URL],
        limit: Int,
        receive: @Sendable ([(item: FileItem, folded: String)], Int, Bool) async -> Void
    ) async {
        var batch: [(item: FileItem, folded: String)] = []
        var scanned = 0
        var collected = 0
        batch.reserveCapacity(4_096)

        for root in roots {
            guard let walker = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: FileItem.resourceKeys,
                options: [.skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            while let url = walker.nextObject() as? URL {
                if Task.isCancelled {
                    await receive(batch, scanned, false)
                    return
                }
                guard let item = try? FileItem(url: url, readsFinderMetadata: false) else { continue }
                // Caches, sandboxes and build output hold most of the files on a Mac and none of the
                // ones anyone searches for. Only folders are pruned: hidden files and folders stay
                // indexed so the hidden filter keeps working.
                if item.isDirectory, shouldSkip(url) {
                    walker.skipDescendants()
                    continue
                }
                scanned += 1
                batch.append((item, fold(item.name)))
                collected += 1
                if batch.count >= 4_096 {
                    await receive(batch, scanned, false)
                    batch.removeAll(keepingCapacity: true)
                }
                if collected >= limit {
                    await receive(batch, scanned, false)
                    return
                }
            }
        }
        await receive(batch, scanned, true)
    }

    private static let skippedNames: Set<String> = [
        "node_modules", ".git", ".build", "DerivedData", "Caches", "Containers", "Group Containers",
        "Metadata", "MobileSync", "Archives", "SDKStatCaches.noindex", ".Trash",
    ]

    /// Dot folders that only hold caches or package-manager downloads. They are pruned by name rather
    /// than all hidden folders being pruned, so `.config`, `.ssh` or `.claude` is walked and a search
    /// with hidden items on finds what is inside them.
    private static let skippedHiddenNames: Set<String> = [
        ".cache", ".npm", ".cargo", ".rustup", ".gradle", ".m2", ".ivy2", ".bun", ".pnpm-store",
        ".volta", ".nvm", ".docker", ".swiftpm", ".stack", ".cocoapods", ".pub-cache",
        ".Spotlight-V100", ".fseventsd", ".TemporaryItems", ".DocumentRevisions-V100",
    ]

    private static let hiddenLibrary = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        .appending(path: "Library", directoryHint: .isDirectory).path

    /// Caches, sandboxes, build output and `~/Library` hold millions of items nobody searches for: the
    /// difference between a two-second and a two-minute index. iCloud Drive lives under
    /// `Library/Mobile Documents` and is walked.
    private static func shouldSkip(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if skippedNames.contains(name) || skippedHiddenNames.contains(name) { return true }
        if url.deletingLastPathComponent().path == hiddenLibrary, name != "Mobile Documents" { return true }
        return false
    }

    /// `<folder>/`, so `/Users/ann/Doc` does not also match `/Users/ann/Documents`.
    private static func prefix(of root: URL) -> String {
        let path = root.standardizedFileURL.path
        return path.hasSuffix("/") ? path : path + "/"
    }

    static func fold(_ name: String) -> String {
        SearchQuery.fold(name)
    }
}
