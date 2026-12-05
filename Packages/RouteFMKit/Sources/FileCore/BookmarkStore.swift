import Foundation

/// Persists security-scoped bookmarks for folders the user granted access to.
///
/// The app is sandboxed (Mac App Store and iOS), so every location outside the
/// container must come from a user selection (NSOpenPanel / document picker) and
/// be re-opened through a bookmark on later launches.
@MainActor
public final class BookmarkStore {
    public struct Location: Identifiable, Hashable, Sendable {
        public var id: URL { url }
        public let url: URL
        public let isStale: Bool
    }

    private let defaults: UserDefaults
    private let key: String
    private var activeURLs: Set<URL> = []

    public init(defaults: UserDefaults = .standard, key: String = "grantedLocationBookmarks") {
        self.defaults = defaults
        self.key = key
    }

    /// Saves a bookmark for a URL the user just picked. The URL must already be accessible.
    public func add(_ url: URL) throws {
        let data = try url.bookmarkData(options: Self.creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        var stored = storedBookmarks
        stored[url.standardizedFileURL.path] = data
        defaults.set(stored, forKey: key)
    }

    public func remove(_ url: URL) {
        stopAccessing(url)
        var stored = storedBookmarks
        stored[url.standardizedFileURL.path] = nil
        defaults.set(stored, forKey: key)
    }

    /// Resolves all bookmarks and starts accessing them. Stale bookmarks are refreshed.
    public func restore() -> [Location] {
        var locations: [Location] = []
        for (path, data) in storedBookmarks {
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: Self.resolutionOptions, relativeTo: nil, bookmarkDataIsStale: &isStale) else {
                continue
            }
            startAccessing(url)
            if isStale {
                var stored = storedBookmarks
                stored[path] = nil
                defaults.set(stored, forKey: key)
                try? add(url)
            }
            locations.append(Location(url: url, isStale: isStale))
        }
        return locations.sorted { $0.url.path < $1.url.path }
    }

    public func startAccessing(_ url: URL) {
        guard !activeURLs.contains(url), url.startAccessingSecurityScopedResource() else { return }
        activeURLs.insert(url)
    }

    public func stopAccessing(_ url: URL) {
        guard activeURLs.remove(url) != nil else { return }
        url.stopAccessingSecurityScopedResource()
    }

    private var storedBookmarks: [String: Data] {
        defaults.dictionary(forKey: key) as? [String: Data] ?? [:]
    }

    #if os(macOS)
    private static let creationOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let resolutionOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
    private static let creationOptions: URL.BookmarkCreationOptions = [.minimalBookmark]
    private static let resolutionOptions: URL.BookmarkResolutionOptions = []
    #endif
}
