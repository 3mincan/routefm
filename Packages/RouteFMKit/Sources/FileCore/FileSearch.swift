import Foundation
import UniformTypeIdentifiers

/// Extra conditions for a search, combined with the text query; every field defaults to "no condition".
public struct SearchFilters: Sendable, Equatable {
    /// What kind of item to keep. `.any` keeps everything the query matches.
    public enum Kind: String, CaseIterable, Sendable {
        case any, folders, images, documents, audio, video, archives
    }

    /// Size bands for files; folders have no size and never match a band.
    public enum Size: String, CaseIterable, Sendable {
        case any, underOneMegabyte, oneToHundredMegabytes, overHundredMegabytes

        var range: ClosedRange<Int64>? {
            switch self {
            case .any: nil
            case .underOneMegabyte: 0...1_000_000
            case .oneToHundredMegabytes: 1_000_001...100_000_000
            case .overHundredMegabytes: 100_000_001...Int64.max
            }
        }
    }

    /// How recently the item changed; `.any` keeps everything.
    public enum Age: String, CaseIterable, Sendable {
        case any, today, lastSevenDays, lastThirtyDays, thisYear

        func startDate(now: Date = Date(), calendar: Calendar = .current) -> Date? {
            switch self {
            case .any: nil
            case .today: calendar.startOfDay(for: now)
            case .lastSevenDays: now.addingTimeInterval(-7 * 86_400)
            case .lastThirtyDays: now.addingTimeInterval(-30 * 86_400)
            case .thisYear: calendar.date(from: calendar.dateComponents([.year], from: now)) ?? now
            }
        }
    }

    public var kind: Kind
    public var size: Size
    public var age: Age
    /// Also walk the folders inside the one being searched.
    public var searchesSubfolders: Bool
    public var includesHiddenFiles: Bool
    /// Stops after this many matches; the stream ends normally.
    public var limit: Int

    public init(
        kind: Kind = .any,
        size: Size = .any,
        age: Age = .any,
        searchesSubfolders: Bool = true,
        includesHiddenFiles: Bool = false,
        limit: Int = 2_000
    ) {
        self.kind = kind
        self.size = size
        self.age = age
        self.searchesSubfolders = searchesSubfolders
        self.includesHiddenFiles = includesHiddenFiles
        self.limit = limit
    }

    func matches(_ item: FileItem, since: Date?, sizeRange: ClosedRange<Int64>?) -> Bool {
        if let sizeRange {
            guard let size = item.size, sizeRange.contains(size) else { return false }
        }
        if let since {
            guard let date = item.modificationDate, date >= since else { return false }
        }
        return kind.matches(item)
    }
}

extension SearchFilters.Kind {
    func matches(_ item: FileItem) -> Bool {
        switch self {
        case .any:
            true
        case .folders:
            item.isNavigable
        case .images:
            Self.conforms(item, to: .image)
        case .documents:
            Self.conforms(item, to: .text) || Self.conforms(item, to: .pdf) || Self.conforms(item, to: .rtf)
                || Self.documentExtensions.contains(Self.fileExtension(of: item))
        case .audio:
            Self.conforms(item, to: .audio)
        case .video:
            Self.conforms(item, to: .movie)
        case .archives:
            Self.archiveExtensions.contains(Self.fileExtension(of: item))
        }
    }

    private static let documentExtensions: Set<String> = [
        "doc", "docx", "pages", "xls", "xlsx", "numbers", "ppt", "pptx", "key", "csv", "md", "json", "xml", "epub",
    ]
    private static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "jar", "zst",
    ]

    private static func fileExtension(of item: FileItem) -> String {
        item.url.pathExtension.lowercased()
    }

    private static func conforms(_ item: FileItem, to type: UTType) -> Bool {
        guard !item.isDirectory, let identifier = item.contentType, let contentType = UTType(identifier) else { return false }
        return contentType.conforms(to: type)
    }
}

/// Walks a folder off the main actor and streams matching items in batches, so a large tree shows
/// results as it is read and a cancelled search stops walking almost immediately.
public struct FileSearch: Sendable {
    public init() {}

    public func results(
        for query: String,
        in directory: URL,
        filters: SearchFilters = SearchFilters()
    ) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let since = filters.age.startDate()
                let sizeRange = filters.size.range

                var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
                if !filters.includesHiddenFiles {
                    options.insert(.skipsHiddenFiles)
                }
                guard let walker = FileManager.default.enumerator(
                    at: directory,
                    includingPropertiesForKeys: FileItem.resourceKeys,
                    options: options,
                    errorHandler: { _, _ in true }
                ) else {
                    continuation.finish()
                    return
                }

                var batch: [FileItem] = []
                var found = 0
                // `nextObject` drives the enumerator by hand: its iterator is unavailable from async code.
                while let url = walker.nextObject() as? URL {
                    if Task.isCancelled { break }
                    guard let item = try? FileItem(url: url, readsFinderMetadata: false) else { continue }
                    if item.isDirectory, !filters.searchesSubfolders {
                        walker.skipDescendants()
                    }
                    if !filters.includesHiddenFiles, item.isHidden { continue }
                    guard filters.matches(item, since: since, sizeRange: sizeRange) else { continue }
                    if !trimmed.isEmpty, !Self.matches(trimmed, item.name) { continue }

                    batch.append(item)
                    found += 1
                    if batch.count >= 64 || found >= filters.limit {
                        continuation.yield(batch)
                        batch.removeAll(keepingCapacity: true)
                    }
                    if found >= filters.limit { break }
                    if found.isMultiple(of: 512) { await Task.yield() }
                }
                if !batch.isEmpty {
                    continuation.yield(batch)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Case-, diacritic- and width-insensitive substring match, like Finder's search field.
    static func matches(_ query: String, _ name: String) -> Bool {
        name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
    }
}
