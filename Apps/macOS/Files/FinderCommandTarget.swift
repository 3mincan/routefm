import Foundation

/// What the Finder-style menu commands act on: a local Files pane or a Remote pane.
@MainActor
protocol FinderCommandTarget {
    var hasSelection: Bool { get }
    var canCreateItems: Bool { get }
    var canPaste: Bool { get }
    var canMoveHere: Bool { get }
    var canDuplicate: Bool { get }
    /// Local panes support Forward, the Go menu's folders, Go to Folder and Quick Look.
    var isLocal: Bool { get }
    /// "Move to Trash" locally, "Delete…" on servers (no Trash there).
    var deleteTitle: String { get }

    func open()
    func newFolder()
    func duplicate()
    func delete()
    func beginRename()
    func copyToPasteboard()
    func paste(moving: Bool)
    func toggleHiddenFiles()
    func togglePreview()
    func goBack()
    func goForward()
    func goUp()
    func go(to url: URL)
    func goToFolder()
    /// Find ▸ Find… (⌘F) opens the pane's search field.
    func find()
}

extension FinderCommandTarget {
    /// Remote panes have no search of their own yet, so ⌘F does nothing there.
    func find() {}
}
