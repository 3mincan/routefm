import AppKit
import FileCore
import Foundation
import RemoteCore
import UniformTypeIdentifiers

/// Remote items copied with ⌘C, valid while the system pasteboard hasn't changed since.
@MainActor
struct RemoteClipboard {
    let panel: RemotePanelModel
    let items: [RemoteItem]
    let changeCount: Int

    var isCurrent: Bool { panel.isConnected && changeCount == NSPasteboard.general.changeCount }
}

extension RemotePanelModel {
    /// Folders open in the pane; files are downloaded to a cache and opened in their default app.
    func openSelection() {
        let selected = selectedRemoteItems
        if selected.count == 1, let item = selected.first, item.isDirectory {
            open(item.path)
            return
        }
        let files = selected.filter { !$0.isDirectory }
        guard !files.isEmpty else { return }
        run(String(localized: "Opening"), count: files.count) { step in
            for url in try await self.cachedCopies(of: files) {
                NSWorkspace.shared.open(url)
                await step()
            }
        }
    }

    /// A dragged row: Finder downloads it where it's dropped; RouteFM panes read its URL.
    func pasteboardWriter(for row: FileItem) -> (any NSPasteboardWriting)? {
        guard let item = remoteItem(for: row.id) else { return nil }
        let type = item.isDirectory ? UTType.folder : UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
        let provider = RemoteItemPromise(fileType: type.identifier, delegate: promises)
        provider.userInfo = row.url
        return provider
    }

    /// Asks first: servers have no Trash.
    func confirmDelete() {
        let items = selectedRemoteItems
        guard !items.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = items.count == 1
            ? String(localized: "Delete “\(items[0].name)” from \(connection.name)?")
            : String(localized: "Delete \(items.count) items from \(connection.name)?")
        alert.informativeText = String(localized: "Servers have no Trash: this can’t be undone.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        delete(items)
    }
}

/// Writes server rows dropped in Finder or another app: downloads each to the folder it was dropped in.
@MainActor
final class RemoteFilePromises: NSObject, NSFilePromiseProviderDelegate {
    private weak var panel: RemotePanelModel?

    init(panel: RemotePanelModel) {
        self.panel = panel
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        let id = provider.userInfo as? URL
        return MainActor.assumeIsolated {
            guard let id else { return "Untitled" }
            return panel?.remoteItem(for: id)?.name ?? id.lastPathComponent
        }
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping ((any Error)?) -> Void) {
        nonisolated(unsafe) let done = completionHandler
        let id = provider.userInfo as? URL
        MainActor.assumeIsolated {
            guard let id, let panel, let item = panel.remoteItem(for: id) else {
                done(CocoaError(.fileNoSuchFile))
                return
            }
            let source = panel.source
            Task {
                // Download next to nothing the user has, then move it to the name Finder picked.
                let temporary = URL.temporaryDirectory.appending(path: "RemoteDrag-\(UUID().uuidString)", directoryHint: .isDirectory)
                defer { try? FileManager.default.removeItem(at: temporary) }
                do {
                    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
                    let local = try await source.download(item, into: temporary)
                    try FileManager.default.moveItem(at: local, to: url)
                    done(nil)
                } catch {
                    panel.failure = error.localizedDescription
                    done(error)
                }
            }
        }
    }
}
