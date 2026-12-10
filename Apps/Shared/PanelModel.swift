import FileCore
import Foundation
import Observation

/// How wide a search runs: the folder the pane shows, or every folder the shared index covers.
enum SearchScope: String, CaseIterable, Identifiable {
    case folder, everywhere

    var id: Self { self }
}

/// State of a single file panel: the current directory, its items and navigation history.
@MainActor
@Observable
final class PanelModel {
    private(set) var directory: URL?
    private(set) var items: [FileItem] = []
    private(set) var error: String?
    /// The sandbox has no permission for `directory` yet; the user must grant it once.
    private(set) var needsAccess = false
    var selection: Set<FileItem.ID> = []
    /// The item being renamed inline (Return in the list).
    var renamingID: FileItem.ID?
    var options = ListingOptions() {
        didSet {
            guard options != oldValue else { return }
            // The pane's Hidden Files toggle also decides what a search returns: showing hidden items
            // and then searching for one has to find it.
            if options.showsHiddenFiles != oldValue.showsHiddenFiles {
                searchFilters.includesHiddenFiles = options.showsHiddenFiles
            }
            // Choosing a column while results are listed sorts the results by it, without searching again.
            if isSearching, options.showsHiddenFiles == oldValue.showsHiddenFiles {
                sortsByRelevance = false
                items = DirectoryLister.sorted(items, options: options)
                return
            }
            reload()
        }
    }

    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    private let lister = DirectoryLister()
    private var pendingSelection: [URL]?
    private var loadTask: Task<Void, Never>?
    /// Follows the listed folder on disk; restarted whenever another folder is listed.
    private var watchTask: Task<Void, Never>?
    private var watchedDirectory: URL?

    // MARK: Search

    /// Text typed in the pane's search field. While a search is on, each change starts it again.
    var searchQuery = "" {
        didSet { if isSearching, searchQuery != oldValue { startSearch() } }
    }
    /// Kind, size and date conditions; changing one restarts a running search.
    var searchFilters = SearchFilters() {
        didSet { if isSearching, searchFilters != oldValue { startSearch() } }
    }
    /// This folder, or everywhere the index covers; changing it restarts a running search.
    var searchScope = SearchScope.folder {
        didSet { if isSearching, searchScope != oldValue { startSearch() } }
    }
    /// True while results replace the folder's own listing. `items` then holds the matches.
    private(set) var isSearching = false
    /// The walk reached the end (or the limit); `isSearching` stays true until search closes.
    private(set) var isSearchComplete = false
    /// "Everywhere" searches are waiting for the index's first walk (or a rebuild) to finish.
    private(set) var isIndexing = false
    /// Search results are listed best match first until a column is chosen to sort them by.
    private(set) var sortsByRelevance = false
    /// The folder the topmost open search is scoped to; kept so Scope can narrow the results.
    private(set) var searchDirectory: URL?
    /// The app's shared `FileSearchIndex`, handed over by `AppModel`; nil until then.
    @ObservationIgnored var searchIndex: FileSearchIndex?

    private let searcher = FileSearch()
    #if os(macOS)
    /// The system's own index: macOS keeps it current, so searching it costs no build of our own.
    private let spotlight = SpotlightSearch()
    #endif
    private var searchTask: Task<Void, Never>?
    private var resultsTask: Task<Void, Never>?
    /// What the AI listed ("here are the similar photos"), shown like search results.
    private(set) var results: [FileItem] = []
    private(set) var resultsTitle: String?
    var isShowingResults: Bool { resultsTitle != nil }
    /// The pane lists Recents (macOS); the sidebar marks its row.
    private(set) var isShowingRecents = false

    /// The single selected item, shown in the preview pane.
    var focusedItem: FileItem? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return items.first { $0.id == id }
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    /// Selected URLs in list order.
    var selectedURLs: [URL] { items.map(\.url).filter(selection.contains) }
    var canGoUp: Bool {
        guard let directory else { return false }
        return directory.pathComponents.count > 1
    }

    func open(_ url: URL, recordHistory: Bool = true) {
        cancelSearch()
        clearResults()
        if recordHistory, let directory, directory != url {
            backStack.append(directory)
            forwardStack.removeAll()
        }
        directory = url
        selection = []
        reload()
    }

    func open(_ item: FileItem) {
        guard item.isNavigable else { return }
        open(item.url)
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        if let directory { forwardStack.append(directory) }
        open(previous, recordHistory: false)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        if let directory { backStack.append(directory) }
        open(next, recordHistory: false)
    }

    /// Reloads, then selects `urls` (e.g. a new folder or pasted items) once they are listed.
    func reload(selecting urls: [URL]) {
        reload()
        pendingSelection = urls
    }

    func goUp() {
        guard let directory, canGoUp else { return }
        open(directory.deletingLastPathComponent())
    }

    func reload() {
        // Listed results are not the folder: re-sort them instead of listing the directory.
        if isShowingResults {
            items = DirectoryLister.sorted(results, options: options)
            return
        }
        guard let directory else { return }
        if isSearching {
            startSearch(in: directory)
            return
        }
        loadTask?.cancel()
        loadTask = Task {
            do {
                let items = try await lister.contents(of: directory, options: options)
                guard !Task.isCancelled else { return }
                self.items = items
                self.error = nil
                if let pending = self.pendingSelection {
                    let wanted = Set(pending.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
                    self.selection = Set(items.map(\.url).filter { wanted.contains($0.standardizedFileURL.resolvingSymlinksInPath().path) })
                    self.pendingSelection = nil
                } else if !self.selection.isEmpty {
                    // A selected item deleted or moved outside the app is no longer there to act on.
                    self.selection.formIntersection(items.map(\.id))
                }
                self.needsAccess = false
                self.watch(directory)
            } catch is CancellationError {
            } catch {
                self.items = []
                self.error = error.localizedDescription
                self.needsAccess = UserDirectories.isPermissionError(error)
            }
        }
    }

    // MARK: Watching

    /// Lists the folder again whenever its entries change on disk (Finder, Terminal, another pane).
    private func watch(_ directory: URL) {
        guard watchedDirectory != directory else { return }
        watchTask?.cancel()
        watchedDirectory = directory
        watchTask = Task { [weak self] in
            for await _ in DirectoryWatcher.changes(of: directory) {
                // A copy or unzip changes the folder many times; list once it settles.
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                guard self.directory == directory, !self.isSearching, !self.isShowingResults else { continue }
                self.reload()
            }
            // The folder was deleted or moved: watch again if it comes back under the same path.
            guard let self, self.watchedDirectory == directory else { return }
            self.watchedDirectory = nil
        }
    }

    // MARK: Search

    /// Starts, or restarts, a search of the folder the pane shows.
    func startSearch() {
        guard let directory else { return }
        startSearch(in: directory)
    }

    private func startSearch(in directory: URL) {
        searchTask?.cancel()
        loadTask?.cancel()
        if !isSearching { sortsByRelevance = true }
        isSearching = true
        isSearchComplete = false
        searchDirectory = directory
        let query = searchQuery
        let filters = searchFilters
        let scope = searchScope
        let index = searchIndex
        searchTask = Task { [weak self] in
            // Coalesce keystrokes: a newer search cancels this one before it reads anything.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            #if os(macOS)
            // Spotlight already holds the index macOS keeps current: complete results, no build, and
            // it covers iCloud Drive and /Library too.
            if SpotlightSearch.isAvailable {
                await self.runSpotlightSearch(query: query, in: scope == .everywhere ? nil : directory, filters: filters)
                return
            }
            #endif
            if let index {
                // Without Spotlight this in-memory index answers for any folder under its roots, so
                // only folders outside them (another volume) need a walk.
                let useIndex = scope == .everywhere ? true : await index.isCovered(directory)
                if useIndex {
                    await self.runIndexSearch(index, within: scope == .everywhere ? nil : directory, query: query, filters: filters)
                    return
                }
            }
            await self.runWalkSearch(in: directory, query: query, filters: filters)
        }
    }

    #if os(macOS)
    /// Streams batches from the system index and replaces the list as each one arrives; Spotlight also
    /// sends updates, so the results stay current while the search stays open.
    private func runSpotlightSearch(query: String, in directory: URL?, filters: SearchFilters) async {
        isIndexing = false
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            isSearchComplete = true
            return
        }
        do {
            for try await batch in spotlight.results(for: query, in: directory, filters: filters) {
                guard !Task.isCancelled else { return }
                items = arranged(batch, ranked: true, query: query)
                error = nil
                needsAccess = false
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        guard !Task.isCancelled else { return }
        isSearchComplete = true
    }

    /// Finder's Recents: everything changed in the last week, newest first, listed in this pane.
    func showRecents() {
        cancelSearch()
        resultsTask?.cancel()
        resultsTitle = String(localized: "Recents")
        isShowingRecents = true
        results = []
        items = []
        error = nil
        needsAccess = false
        isSearchComplete = false
        resultsTask = Task {
            do {
                for try await batch in spotlight.recent() {
                    guard !Task.isCancelled else { return }
                    results = batch
                    items = batch
                    error = nil
                    isSearchComplete = true
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }
    #endif

    /// Reads the shared index, and reads it again while its walk is still publishing: the first
    /// results show immediately and fill in as more of the disk is indexed.
    private func runIndexSearch(
        _ index: FileSearchIndex,
        within root: URL?,
        query: String,
        filters: SearchFilters
    ) async {
        // Files created since the launch walk start matching without waiting for this search.
        Task { await index.refreshIfNeeded() }
        while true {
            let results = await index.search(query, filters: filters, within: root)
            let building = await index.isBuilding
            guard !Task.isCancelled else { return }
            items = arranged(results, ranked: true, query: query)
            error = nil
            needsAccess = false
            isIndexing = building
            isSearchComplete = !building
            guard building else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        }
    }

    /// Search results in the order the pane shows them: best match first, or by the chosen column.
    /// `ranked` says the engine already ordered them (Spotlight and the index); a walk's are not.
    private func arranged(_ results: [FileItem], ranked: Bool, query: String) -> [FileItem] {
        guard sortsByRelevance else { return DirectoryLister.sorted(results, options: options) }
        if ranked { return results }
        let searchQuery = SearchQuery(query)
        // A blank query with only filters has nothing to rank by.
        return searchQuery.isEmpty ? DirectoryLister.sorted(results, options: options) : searchQuery.ranked(results)
    }

    /// Switches listed search results from best-match order to the pane's sort column.
    func sortByColumn() {
        guard sortsByRelevance else { return }
        sortsByRelevance = false
        items = DirectoryLister.sorted(items, options: options)
    }

    /// A folder the index does not cover: walk it on disk and show matches as they arrive.
    private func runWalkSearch(in directory: URL, query: String, filters: SearchFilters) async {
        isIndexing = false
        var found: [FileItem] = []
        do {
            for try await batch in searcher.results(for: query, in: directory, filters: filters) {
                guard !Task.isCancelled else { return }
                found.append(contentsOf: batch)
                items = arranged(found, ranked: false, query: query)
                error = nil
                needsAccess = false
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        guard !Task.isCancelled else { return }
        isSearchComplete = true
    }

    // MARK: AI results

    /// Lists `urls` the way search results are listed. Nothing on disk changes; closing the results
    /// brings the folder back.
    func showResults(_ urls: [URL], title: String) {
        guard !urls.isEmpty else { return }
        cancelSearch()
        resultsTask?.cancel()
        resultsTitle = title
        isShowingRecents = false
        results = []
        items = []
        error = nil
        needsAccess = false
        isSearchComplete = false
        resultsTask = Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                urls.compactMap { try? FileItem(url: $0, readsFinderMetadata: false) }
            }.value
            guard !Task.isCancelled else { return }
            self.results = loaded
            self.items = DirectoryLister.sorted(loaded, options: self.options)
            self.isSearchComplete = true
        }
    }

    /// Back to the folder's own listing.
    func closeResults() {
        guard isShowingResults else { return }
        clearResults()
        items = []
        isSearchComplete = false
        reload()
    }

    private func clearResults() {
        resultsTask?.cancel()
        resultsTask = nil
        resultsTitle = nil
        isShowingRecents = false
        results = []
    }

    /// Leaves search mode and shows the folder again.
    func stopSearch() {
        if isShowingResults {
            closeResults()
            return
        }
        let wasSearching = isSearching
        cancelSearch()
        guard wasSearching else { return }
        items = []
        reload()
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        // Clear the flag first: emptying the query must not start another search.
        isSearching = false
        sortsByRelevance = false
        isSearchComplete = false
        isIndexing = false
        searchDirectory = nil
        searchQuery = ""
    }
}
