import AppKit
import RemoteCore

/// Dragging files between panes, and to and from Finder and other apps.
///
/// Local rows go on the pasteboard as file URLs, so Finder, Mail etc. understand them. Server rows go
/// as a file promise (Finder downloads them where they're dropped) that also carries the row's
/// `routefm-remote://` URL, which lets a RouteFM pane find the server item and its connection.
@MainActor
enum FileDrag {
    nonisolated static let remoteItemType = NSPasteboard.PasteboardType("com.redsoft.routefm.remote-item")

    static let localDropTypes: [NSPasteboard.PasteboardType] = {
        let promised: [NSPasteboard.PasteboardType] = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        return [.fileURL, remoteItemType] + promised
    }()
    static let remoteDropTypes: [NSPasteboard.PasteboardType] = [.fileURL, remoteItemType]

    static func fileURLs(_ info: any NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    static func remoteURLs(_ info: any NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: remoteItemType).flatMap(URL.init(string:)) }
    }

    static func filePromises(_ info: any NSDraggingInfo) -> [NSFilePromiseReceiver] {
        info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
    }

    /// Finder's rule: move within a volume, copy across volumes; ⌥ forces a copy, ⌘ a move.
    static func localOperation(_ info: any NSDraggingInfo, sources: [URL], into folder: URL) -> NSDragOperation {
        let mask = info.draggingSourceOperationMask
        if mask == .copy { return .copy }
        if mask == .generic { return .move }
        return sources.allSatisfy { sameVolume($0, folder) } ? .move : .copy
    }

    private static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let key = URLResourceKey.volumeIdentifierKey
        guard let first = try? a.resourceValues(forKeys: [key]).volumeIdentifier as? NSObject,
              let second = try? b.resourceValues(forKeys: [key]).volumeIdentifier as? NSObject else { return false }
        return first.isEqual(second)
    }
}

extension AppModel {
    /// The connected Remote pane and server items behind dragged `routefm-remote://` URLs.
    func remoteItems(for urls: [URL]) -> (panel: RemotePanelModel, items: [RemoteItem])? {
        for panel in [leftPane.remote, rightPane.remote].compactMap(\.self) where panel.isConnected {
            let items = urls.compactMap(panel.remoteItem(for:))
            if !items.isEmpty { return (panel, items) }
        }
        return nil
    }
}

/// A server row on the drag pasteboard: a file promise for Finder plus the row's URL for RouteFM panes.
final class RemoteItemPromise: NSFilePromiseProvider {
    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [FileDrag.remoteItemType]
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == FileDrag.remoteItemType { return (userInfo as? URL)?.absoluteString }
        return super.pasteboardPropertyList(forType: type)
    }
}
