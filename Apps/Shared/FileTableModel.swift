import FileCore
import Foundation

/// What the native file list shows and edits: local folders (`PanelModel`) and servers (`RemotePanelModel`).
@MainActor
protocol FileTableModel: AnyObject {
    var items: [FileItem] { get }
    var selection: Set<FileItem.ID> { get set }
    var renamingID: FileItem.ID? { get set }
    var options: ListingOptions { get set }
}

extension PanelModel: FileTableModel {}
