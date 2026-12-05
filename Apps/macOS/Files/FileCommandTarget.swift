import AppKit
import FileCore
import SwiftUI

/// Finder-style commands for one Files pane, used by the menu bar (⌘⌫, ⌘D, ⌘C/⌘V, ⇧⌘N, Return, …).
/// Every change registers with the window's undo manager, so ⌘Z reverses it.
@MainActor
struct FileCommandTarget: FinderCommandTarget {
    let pane: PaneModel
    let undoManager: UndoManager?
    /// Server items copied with ⌘C in a Remote pane; ⌘V here downloads them.
    var remoteClipboard: RemoteClipboard?

    private var panel: PanelModel { pane.files }
    private let operations = FileOperations()

    var hasSelection: Bool { !panel.selection.isEmpty }
    var directory: URL? { panel.directory }
    var canCreateItems: Bool { directory != nil }
    var canMoveHere: Bool { directory != nil && hasLocalFilesOnPasteboard }
    var canDuplicate: Bool { hasSelection }
    var isLocal: Bool { true }
    var deleteTitle: String { String(localized: "Move to Trash") }
    func delete() { moveToTrash() }

    // MARK: File

    /// Folders open in the pane; files in their default app.
    func open() {
        let urls = panel.selectedURLs
        if urls.count == 1, let item = panel.items.first(where: { $0.url == urls[0] }), item.isNavigable {
            panel.open(item)
        } else {
            for url in urls { NSWorkspace.shared.open(url) }
        }
    }

    func newFolder() {
        guard let directory else { return }
        perform(String(localized: "New Folder")) { await operations.newFolder(in: directory) } then: { result in
            panel.reload(selecting: result.items)
            panel.renamingID = result.items.first
        }
    }

    func duplicate() {
        let urls = panel.selectedURLs
        perform(String(localized: "Duplicate")) { await operations.duplicate(urls) }
    }

    func moveToTrash() {
        let urls = panel.selectedURLs
        perform(String(localized: "Move to Trash"), selectsResult: false) { await operations.moveToTrash(urls) }
    }

    /// Uninstall…: the app and the leftovers chosen in its sheet go to the Trash as one undoable step.
    /// An item only an administrator may move (an App Store app) is handed to the Finder, which asks.
    func uninstall(_ urls: [URL]) {
        let operations = FileOperations(trash: Self.trashAskingForPermission)
        perform(String(localized: "Uninstall"), selectsResult: false) { await operations.moveToTrash(urls) }
    }

    private nonisolated static let trashAskingForPermission: FileOperations.Trash = { url in
        do {
            return try FileOperations.systemTrash(url)
        } catch {
            guard isPermissionError(error) else { throw error }
            return try recycleWithAuthorization(url)
        }
    }

    private nonisolated static func isPermissionError(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == CocoaError.fileWriteNoPermission.rawValue { return true }
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return [error, underlying].contains { $0?.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains($0?.code ?? 0) }
    }

    /// NSWorkspace asks for an administrator's password the way the Finder does.
    private nonisolated static func recycleWithAuthorization(_ url: URL) throws -> URL {
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var outcome: Swift.Result<URL, any Error> = .success(url)
        NSWorkspace.shared.recycle([url]) { trashed, error in
            if let error { outcome = .failure(error) } else { outcome = .success(trashed[url] ?? url) }
            semaphore.signal()
        }
        semaphore.wait()
        return try outcome.get()
    }

    func beginRename() {
        guard panel.selection.count == 1 else { return }
        panel.renamingID = panel.selection.first
    }

    func rename(_ url: URL, to name: String) {
        panel.renamingID = nil
        perform(String(localized: "Rename")) { await operations.rename(url, to: name) }
    }

    // MARK: Context menu (Finder's file menu)

    /// Open With ▸ an app the user picked.
    func open(with app: URL) {
        let urls = panel.selectedURLs
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            Task { @MainActor in NSAlert(error: error).runModal() }
        }
    }

    /// Get Info: the Finder's own Info window, through the "Show Info" service it publishes.
    func getInfo() {
        let urls = panel.selectedURLs.isEmpty ? directory.map { [$0] } ?? [] : panel.selectedURLs
        guard !urls.isEmpty else { return }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("RouteFM.GetInfo"))
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        if !NSPerformService("Finder/Show Info", pasteboard) {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    func compress() {
        let urls = panel.selectedURLs
        perform(String(localized: "Compress")) { await operations.compress(urls) }
    }

    func makeAlias() {
        let urls = panel.selectedURLs
        perform(String(localized: "Make Alias")) { await operations.makeAlias(urls) }
    }

    func newFolderWithSelection() {
        let urls = panel.selectedURLs
        guard !urls.isEmpty else { return }
        perform(String(localized: "New Folder with Selection")) { await operations.newFolder(with: urls) } then: { result in
            panel.renamingID = result.items.first
        }
    }

    /// Tags ▸ a colour: on for every selected item, or off when they all have it already.
    func toggleTag(_ tag: String) {
        let urls = panel.selectedURLs
        let enabled = !urls.allSatisfy { (try? FileOperations.readTags(of: $0).contains(tag)) == true }
        perform(String(localized: "Tags")) { await operations.setTag(tag, on: urls, enabled: enabled) }
    }

    /// Copy "name" as Pathname (⌥ in the context menu).
    func copyPaths() {
        let paths = panel.selectedURLs.map { $0.path(percentEncoded: false) }
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    // MARK: Edit

    func copyToPasteboard() {
        let urls = panel.selectedURLs
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    private var hasLocalFilesOnPasteboard: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    var canPaste: Bool {
        directory != nil && (hasLocalFilesOnPasteboard || remoteClipboard?.isCurrent == true)
    }

    /// ⌘V copies (or downloads server items copied with ⌘C), ⌥⌘V moves (Move Item Here).
    func paste(moving: Bool = false) {
        if !moving, let directory, let clipboard = remoteClipboard, clipboard.isCurrent {
            let panel = panel
            clipboard.panel.download(clipboard.items, into: directory) {
                panel.reload(selecting: clipboard.items.map { directory.appending(path: $0.name) })
            }
            return
        }
        guard let directory,
              let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return }
        perform(moving ? String(localized: "Move") : String(localized: "Paste")) {
            moving ? await operations.move(urls, into: directory) : await operations.copy(urls, into: directory)
        }
    }

    // MARK: Drag and drop

    /// Copies or moves dropped files into `folder`; `completion` runs afterwards (e.g. to refresh the
    /// pane they were dragged from).
    func drop(_ urls: [URL], into folder: URL, moving: Bool, then completion: @escaping @MainActor () -> Void = {}) {
        perform(moving ? String(localized: "Move") : String(localized: "Copy")) {
            moving ? await operations.move(urls, into: folder) : await operations.copy(urls, into: folder)
        } then: { _ in completion() }
    }

    /// Files promised by another app (e.g. Photos, Mail) are written into `folder`.
    func receive(_ promises: [NSFilePromiseReceiver], into folder: URL) {
        let panel = panel
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                MainActor.assumeIsolated {
                    if let error {
                        NSAlert(error: error).runModal()
                    } else {
                        panel.reload(selecting: [url])
                    }
                }
            }
        }
    }

    // MARK: View / Go

    func toggleHiddenFiles() { panel.options.showsHiddenFiles.toggle() }
    func togglePreview() { pane.isPreviewVisible.toggle() }
    func goBack() { panel.goBack() }
    func goForward() { panel.goForward() }
    func goUp() { panel.goUp() }
    func go(to url: URL) { panel.open(url) }
    func goToFolder() { pane.isGoingToFolder = true }
    /// ⌘F: shows the search field above the list; the folder stays as the search's starting point.
    func find() { pane.isSearchVisible = true }

    // MARK: Undo plumbing

    private func perform(
        _ actionName: String,
        selectsResult: Bool = true,
        _ operation: @escaping @MainActor () async -> FileOperations.Result,
        then completion: @escaping @MainActor (FileOperations.Result) -> Void = { _ in }
    ) {
        let panel = panel
        let operations = operations
        let undoManager = undoManager
        Task {
            let result = await operation()
            // New, copied, moved and renamed items get selected where they now are.
            panel.reload(selecting: selectsResult ? result.items : [])
            completion(result)
            if !result.failures.isEmpty {
                let alert = NSAlert()
                alert.messageText = String(localized: "Some items could not be changed")
                alert.informativeText = result.failures.joined(separator: "\n")
                alert.runModal()
            }
            guard !result.undo.isEmpty else { return }
            undoManager?.registerUndo(withTarget: panel) { panel in
                Task { @MainActor in
                    _ = await operations.undo(result.undo)
                    panel.reload()
                }
            }
            undoManager?.setActionName(actionName)
        }
    }
}
