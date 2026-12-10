import FileCore
import Foundation

/// What the native file list shows and edits: local folders (`PanelModel`) and servers (`RemotePanelModel`).
@MainActor
protocol FileTableModel: AnyObject {
    var items: [FileItem] { get }
    var selection: Set<FileItem.ID> { get set }
    var renamingID: FileItem.ID? { get set }
    var options: ListingOptions { get set }
    /// The rows are search results in best-match order rather than sorted by a column.
    var sortsByRelevance: Bool { get }
    /// Leaves best-match order for the sort column; called before a column is chosen.
    func sortByColumn()
}

extension FileTableModel {
    var sortsByRelevance: Bool { false }
    func sortByColumn() {}
}

extension PanelModel: FileTableModel {}
