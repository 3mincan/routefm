import FileCore
import Foundation
import Observation
import RemoteCore
import UniformTypeIdentifiers

/// A pane browsing a server: listing, navigation, and the operations the Remote pane offers (from its
/// toolbar, context menu, Finder shortcuts and the AI), with one progress indicator for long transfers.
/// Items are shown as `FileItem`s with `routefm-remote://` URLs; `remoteItem(for:)` maps them back.
@MainActor
@Observable
final class RemotePanelModel: FileTableModel {
    let connection: RemoteConnection
    let source: any RemoteFileSource
    private(set) var path: String
    private(set) var items: [FileItem] = []
    private(set) var error: String?
    private(set) var isLoading = false
    private(set) var isConnected = true
    /// A running multi-item operation (shown with a progress bar and Stop button).
    private(set) var transfer: (title: String, done: Int, total: Int)?
    /// The last error, shown as an alert.
    var failure: String?
    var selection: Set<FileItem.ID> = []
    var renamingID: FileItem.ID?
    var options = ListingOptions() {
        didSet {
            if options.showsHiddenFiles != oldValue.showsHiddenFiles {
                reload()
            } else if options != oldValue {
                items = DirectoryLister.sorted(items, options: options)
            }
        }
    }

    @ObservationIgnored private var remoteItems: [URL: RemoteItem] = [:]
    @ObservationIgnored private var backStack: [String] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var transferTask: Task<Void, Never>?
    #if os(macOS)
    @ObservationIgnored lazy var promises = RemoteFilePromises(panel: self)
    #endif

    /// Starts in `path`, or the server's start folder.
    init(connection: RemoteConnection, source: any RemoteFileSource, path: String? = nil) {
        self.connection = connection
        self.source = source
        self.path = path ?? source.rootPath
        reload()
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoUp: Bool { !path.isEmpty && path != "/" }
    /// Shown in the toolbar, e.g. "/home/me/Photos" or "photos/2024/".
    var displayPath: String { path.isEmpty ? "/" : path }

    func remoteItem(for id: FileItem.ID) -> RemoteItem? { remoteItems[id] }
    var selectedRemoteItems: [RemoteItem] { items.compactMap { selection.contains($0.id) ? remoteItems[$0.id] : nil } }

    func open(_ path: String, recordHistory: Bool = true) {
        if recordHistory, path != self.path { backStack.append(self.path) }
        self.path = path
        selection = []
        reload()
    }

    func open(_ item: FileItem) {
        guard let remote = remoteItems[item.id], remote.isDirectory else { return }
        open(remote.path)
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        open(previous, recordHistory: false)
    }

    func goUp() {
        guard canGoUp else { return }
        open(RemotePath.parent(of: path))
    }

    func reload(selecting names: Set<String> = [], renaming: String? = nil) {
        loadTask?.cancel()
        isLoading = true
        let path = path
        loadTask = Task {
            do {
                let listing = try await source.list(path)
                guard !Task.isCancelled else { return }
                var map: [URL: RemoteItem] = [:]
                let files = listing.map { remote in
                    let url = Self.url(for: remote, connection: connection.id)
                    map[url] = remote
                    return FileItem(
                        url: url,
                        name: remote.name,
                        isDirectory: remote.isDirectory,
                        isHidden: remote.name.hasPrefix("."),
                        size: remote.size,
                        modificationDate: remote.modified,
                        contentType: remote.isDirectory ? UTType.folder.identifier : UTType(filenameExtension: (remote.name as NSString).pathExtension)?.identifier
                    )
                }
                remoteItems = map
                items = DirectoryLister.sorted(options.showsHiddenFiles ? files : files.filter { !$0.isHidden }, options: options)
                if !names.isEmpty { selection = Set(items.filter { names.contains($0.name) }.map(\.id)) }
                if let renaming { renamingID = items.first { $0.name == renaming }?.id }
                error = nil
            } catch is CancellationError {
            } catch {
                items = []
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    // MARK: Operations

    func disconnect() {
        transferTask?.cancel()
        isConnected = false
        let source = source
        Task { await source.disconnect() }
    }

    func cancelTransfer() {
        transferTask?.cancel()
    }

    /// Copies server items into a local folder.
    func download(_ items: [RemoteItem], into folder: URL, then completion: @escaping @MainActor () -> Void = {}) {
        let source = source
        run(String(localized: "Downloading"), count: items.count) { step in
            for item in items {
                _ = try await source.download(item, into: folder)
                await step()
            }
        } completion: { completion() }
    }

    /// Uploads local files and folders into `folder` (a path on the server), or the current folder.
    func upload(_ files: [URL], into folder: String? = nil) {
        let source = source
        let path = folder ?? path
        run(String(localized: "Uploading"), count: files.count) { step in
            for file in files {
                let accessing = file.startAccessingSecurityScopedResource()
                defer { if accessing { file.stopAccessingSecurityScopedResource() } }
                try await source.upload(file, into: path)
                await step()
            }
        } completion: { [weak self] in
            self?.reload(selecting: folder == nil ? Set(files.map(\.lastPathComponent)) : [])
        }
    }

    /// Moves items into a folder on the same server (drag onto a folder row).
    func move(_ items: [RemoteItem], into folder: String) {
        let source = source
        run(String(localized: "Moving"), count: items.count) { step in
            for item in items where RemotePath.parent(of: item.path) != folder {
                try await source.rename(item, to: RemotePath.join(folder, item.name) + (item.isDirectory && item.path.hasSuffix("/") ? "/" : ""))
                await step()
            }
        } completion: { [weak self] in self?.reload() }
    }

    /// Copies items from another (or the same) server into the current folder, via a temporary download.
    func copy(_ items: [RemoteItem], from other: RemotePanelModel, into folder: String? = nil) {
        let source = source
        let otherSource = other.source
        let path = folder ?? path
        let temporary = URL.temporaryDirectory.appending(path: "RemoteCopy-\(UUID().uuidString)", directoryHint: .isDirectory)
        run(String(localized: "Copying"), count: items.count) { step in
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temporary) }
            for item in items {
                let local = try await otherSource.download(item, into: temporary)
                try await source.upload(local, into: path)
                await step()
            }
        } completion: { [weak self] in self?.reload(selecting: folder == nil ? Set(items.map(\.name)) : []) }
    }

    /// Finder-style "untitled folder", then inline rename.
    func newFolder() {
        let names = Set(items.map(\.name))
        var name = String(localized: "untitled folder")
        var index = 2
        while names.contains(name) {
            name = String(localized: "untitled folder \(index)")
            index += 1
        }
        let folder = RemotePath.join(path, name)
        Task {
            do {
                try await source.createDirectory(folder)
                reload(selecting: [name], renaming: name)
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    func beginRename() {
        guard selection.count == 1 else { return }
        renamingID = selection.first
    }

    func rename(_ id: FileItem.ID, to newName: String) {
        guard let item = remoteItems[id], !newName.contains("/") else { return }
        Task {
            do {
                try await source.rename(item, to: Self.renamedPath(item, to: newName))
                reload(selecting: [newName])
            } catch {
                failure = error.localizedDescription
                reload()
            }
        }
    }

    static func renamedPath(_ item: RemoteItem, to newName: String) -> String {
        RemotePath.join(RemotePath.parent(of: item.path), newName) + (item.isDirectory && item.path.hasSuffix("/") ? "/" : "")
    }

    /// Downloads files to a cache folder (to open or preview them); returns their local copies.
    func cachedCopies(of files: [RemoteItem]) async throws -> [URL] {
        let cache = URL.cachesDirectory.appending(path: "RemoteOpen/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var urls: [URL] = []
        for file in files {
            urls.append(try await source.download(file, into: cache))
        }
        return urls
    }

    /// Deletes items from the server (permanently: callers confirm first).
    func delete(_ items: [RemoteItem]) {
        let source = source
        run(String(localized: "Deleting"), count: items.count) { step in
            for item in items {
                try await source.delete(item)
                await step()
            }
        } completion: { [weak self] in self?.reload() }
    }

    /// Runs a multi-item operation with the progress bar, Stop button and error alert.
    func run(
        _ title: String,
        count: Int,
        _ body: @escaping @MainActor (_ step: @escaping @MainActor () async -> Void) async throws -> Void,
        completion: @escaping @MainActor () -> Void = {}
    ) {
        transfer = (title, 0, count)
        transferTask = Task {
            do {
                try await body {
                    if let current = self.transfer { self.transfer = (current.title, current.done + 1, current.total) }
                }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            transfer = nil
            transferTask = nil
            completion()
        }
    }

    static func url(for item: RemoteItem, connection: UUID) -> URL {
        var components = URLComponents()
        components.scheme = "routefm-remote"
        components.host = connection.uuidString.lowercased()
        components.path = "/" + item.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return components.url ?? URL(string: "routefm-remote://\(connection.uuidString)")!
    }
}
