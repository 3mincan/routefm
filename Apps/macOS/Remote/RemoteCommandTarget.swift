import AppKit
import RemoteCore

/// Finder shortcuts for a Remote pane. ⌘C keeps the server items in `AppModel.remoteClipboard`
/// (and their paths as text); ⌘V pastes local files (upload) or copied server items (copy).
@MainActor
struct RemoteCommandTarget: FinderCommandTarget {
    let pane: PaneModel
    let remote: RemotePanelModel
    let otherPane: PaneModel
    let model: AppModel

    var localFolder: URL? { otherPane.kind == .files ? otherPane.files.directory : nil }
    var localSelection: [URL] { otherPane.kind == .files ? otherPane.files.selectedURLs : [] }

    var hasSelection: Bool { !remote.selection.isEmpty }
    var canCreateItems: Bool { true }
    var canMoveHere: Bool { false }
    var canDuplicate: Bool { false }
    var isLocal: Bool { false }
    var deleteTitle: String { String(localized: "Delete…") }

    var canPaste: Bool {
        model.remoteClipboard?.isCurrent == true
            || NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    func open() { remote.openSelection() }
    func newFolder() { remote.newFolder() }
    func duplicate() {}
    func delete() { remote.confirmDelete() }
    func beginRename() { remote.beginRename() }

    func copyToPasteboard() {
        let items = remote.selectedRemoteItems
        guard !items.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
        model.remoteClipboard = RemoteClipboard(panel: remote, items: items, changeCount: NSPasteboard.general.changeCount)
    }

    func paste(moving: Bool) {
        if let clipboard = model.remoteClipboard, clipboard.isCurrent {
            remote.copy(clipboard.items, from: clipboard.panel)
        } else if let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            remote.upload(urls)
        }
    }

    func downloadToOtherPane() {
        guard let folder = localFolder else { return }
        let items = remote.selectedRemoteItems
        let destination = otherPane.files
        remote.download(items, into: folder) {
            destination.reload(selecting: items.map { folder.appending(path: $0.name) })
        }
    }

    func toggleHiddenFiles() { remote.options.showsHiddenFiles.toggle() }
    func togglePreview() {}
    func goBack() { remote.goBack() }
    func goForward() {}
    func goUp() { remote.goUp() }
    func go(to url: URL) {}
    func goToFolder() {}
}
