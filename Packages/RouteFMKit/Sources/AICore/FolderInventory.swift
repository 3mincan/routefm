import Foundation
import UniformTypeIdentifiers

/// What the model is told about the folder: names and metadata only, never file contents.
public struct FolderInventory: Sendable {
    public struct Entry: Hashable, Sendable {
        public let relativePath: String
        public let url: URL
        public let isDirectory: Bool
        public let size: Int64?
        public let modified: Date?
        public let contentType: UTType?

        /// "folder", or the lowercased extension ("png", "dmg"), or "file".
        public var kind: String {
            if isDirectory { return "folder" }
            let ext = url.pathExtension.lowercased()
            return ext.isEmpty ? "file" : ext
        }
    }

    public let scope: URL
    public let entries: [Entry]
    /// More items exist than were listed (the model is told so).
    public let isTruncated: Bool
    /// Every item in the folder (not only the listed ones) counted by kind, for the summary line.
    public let kindCounts: [String: Int]
    public let totalCount: Int

    public var imageFiles: [URL] {
        entries.filter { !$0.isDirectory && $0.contentType?.conforms(to: .image) == true }.map(\.url)
    }

    public static func scan(_ scope: URL, includeSubfolders: Bool, limit: Int) async throws -> FolderInventory {
        try await Task.detached(priority: .userInitiated) {
            try scanSynchronously(scope, includeSubfolders: includeSubfolders, limit: limit)
        }.value
    }

    private static func scanSynchronously(_ scope: URL, includeSubfolders: Bool, limit: Int) throws -> FolderInventory {
        do {
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .contentTypeKey]
            let options: FileManager.DirectoryEnumerationOptions = includeSubfolders
                ? [.skipsHiddenFiles, .skipsPackageDescendants]
                : [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]
            guard let enumerator = FileManager.default.enumerator(at: scope, includingPropertiesForKeys: keys, options: options) else {
                throw CocoaError(.fileReadUnknown)
            }
            // Everything is read (up to a sane cap) so the listed part is chosen by name, not by disk order,
            // and the summary can describe the items that don't fit.
            var all: [Entry] = []
            while let url = enumerator.nextObject() as? URL, all.count < scanCap {
                let values = try? url.resourceValues(forKeys: Set(keys))
                all.append(Entry(
                    relativePath: relativePath(of: url, in: scope) ?? url.lastPathComponent,
                    url: url,
                    isDirectory: values?.isDirectory ?? false,
                    size: values?.fileSize.map(Int64.init),
                    modified: values?.contentModificationDate,
                    contentType: values?.contentType
                ))
            }
            all.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            var counts: [String: Int] = [:]
            for entry in all { counts[entry.kind, default: 0] += 1 }
            return FolderInventory(
                scope: scope,
                entries: Array(all.prefix(limit)),
                isTruncated: all.count > limit,
                kindCounts: counts,
                totalCount: all.count
            )
        }
    }

    /// `url`'s path below `scope`, comparing resolved paths (e.g. `/var` is `/private/var` on macOS).
    static func relativePath(of url: URL, in scope: URL) -> String? {
        // `.path` (unlike `path(percentEncoded:)`) has no trailing slash for directories.
        let base = scope.standardizedFileURL.resolvingSymlinksInPath().path
        let parent = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let path = parent.appending(path: url.lastPathComponent).path
        guard path.hasPrefix(base + "/") else { return nil }
        return String(path.dropFirst(base.count + 1))
    }

    private static let scanCap = 20_000

    /// One line per item: `path<TAB>kind<TAB>size<TAB>modified`, kind being "folder" or the extension
    /// (short, so small models fit more lines). A truncated listing ends with counts for the whole folder.
    public func listing() -> String {
        let date = Date.ISO8601FormatStyle().year().month().day()
        var lines = entries.map { entry in
            let size = entry.size.map(Self.compactSize) ?? "-"
            let modified = entry.modified.map { $0.formatted(date) } ?? "-"
            return "\(entry.relativePath)\(entry.isDirectory ? "/" : "")\t\(entry.kind)\t\(size)\t\(modified)"
        }
        if isTruncated {
            let kinds = kindCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(20).map { "\($0.value) \($0.key)" }.joined(separator: ", ")
            lines.append("… (more items not listed) Whole folder: \(totalCount) items: \(kinds)")
        }
        return lines.joined(separator: "\n")
    }

    static func compactSize(_ bytes: Int64) -> String {
        switch bytes {
        case ..<1_000: "\(bytes)B"
        case ..<1_000_000: "\(bytes / 1_000)KB"
        case ..<1_000_000_000: String(format: "%.1fMB", Double(bytes) / 1_000_000)
        default: String(format: "%.1fGB", Double(bytes) / 1_000_000_000)
        }
    }
}
