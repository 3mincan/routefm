import Foundation

public enum SortKey: String, CaseIterable, Sendable {
    case name, size, modificationDate, kind
    case version, comments, dateAdded, creationDate, lastOpenedDate
}

public struct ListingOptions: Sendable, Equatable {
    public var showsHiddenFiles: Bool
    public var sortKey: SortKey
    public var ascending: Bool
    /// Keeps directories above files regardless of the sort key, like Total Commander.
    public var directoriesFirst: Bool

    public init(
        showsHiddenFiles: Bool = false,
        sortKey: SortKey = .name,
        ascending: Bool = true,
        directoriesFirst: Bool = true
    ) {
        self.showsHiddenFiles = showsHiddenFiles
        self.sortKey = sortKey
        self.ascending = ascending
        self.directoriesFirst = directoriesFirst
    }
}

/// Reads directory contents off the main actor.
public struct DirectoryLister: Sendable {
    public init() {}

    public func contents(of directory: URL, options: ListingOptions = .init()) async throws -> [FileItem] {
        try await Task.detached(priority: .userInitiated) {
            let urls = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: FileItem.resourceKeys,
                options: options.showsHiddenFiles ? [] : [.skipsHiddenFiles]
            )
            var items: [FileItem] = []
            items.reserveCapacity(urls.count)
            for url in urls {
                try Task.checkCancellation()
                // Entries can disappear between listing and stat; skip them.
                if let item = try? FileItem(url: url) {
                    items.append(item)
                }
            }
            return Self.sorted(items, options: options)
        }.value
    }

    /// Also used for remote listings, which arrive unsorted.
    public static func sorted(_ items: [FileItem], options: ListingOptions) -> [FileItem] {
        items.sorted { lhs, rhs in
            if options.directoriesFirst, lhs.isNavigable != rhs.isNavigable {
                return lhs.isNavigable
            }
            let order = compare(lhs, rhs, by: options.sortKey)
            if order == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return options.ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private static func compare(_ lhs: FileItem, _ rhs: FileItem, by key: SortKey) -> ComparisonResult {
        switch key {
        case .name:
            return lhs.name.localizedStandardCompare(rhs.name)
        case .size:
            return compareValues(lhs.size ?? -1, rhs.size ?? -1)
        case .modificationDate:
            return compareValues(lhs.modificationDate ?? .distantPast, rhs.modificationDate ?? .distantPast)
        case .kind:
            return (lhs.contentType ?? "").compare(rhs.contentType ?? "")
        case .version:
            // "1.10" sorts after "1.9", as Finder does.
            return (lhs.version ?? "").compare(rhs.version ?? "", options: .numeric)
        case .comments:
            return (lhs.comments ?? "").localizedStandardCompare(rhs.comments ?? "")
        case .dateAdded:
            return compareValues(lhs.dateAdded ?? .distantPast, rhs.dateAdded ?? .distantPast)
        case .creationDate:
            return compareValues(lhs.creationDate ?? .distantPast, rhs.creationDate ?? .distantPast)
        case .lastOpenedDate:
            return compareValues(lhs.lastOpenedDate ?? .distantPast, rhs.lastOpenedDate ?? .distantPast)
        }
    }

    private static func compareValues<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
    }
}
