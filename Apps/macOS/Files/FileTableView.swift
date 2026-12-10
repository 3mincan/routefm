import AppKit
import FileCore
import SwiftUI
import UniformTypeIdentifiers

/// A column the list can show, in header order. The set the user picks is stored in Settings.
enum FileColumn: String, CaseIterable, Identifiable {
    case name, kind, size, version, comments, dateAdded, created, modified, lastOpened

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .kind: String(localized: "Kind")
        case .size: String(localized: "Size")
        case .version: String(localized: "Version")
        case .comments: String(localized: "Comments")
        case .dateAdded: String(localized: "Date Added")
        case .created: String(localized: "Date Created")
        case .modified: String(localized: "Date Modified")
        case .lastOpened: String(localized: "Date Last Opened")
        }
    }

    /// Label for the Settings toggle that shows or hides this column.
    var settingTitle: LocalizedStringKey {
        switch self {
        case .name: "Name column"
        case .kind: "Kind column"
        case .size: "Size column"
        case .version: "Version column"
        case .comments: "Comments column"
        case .dateAdded: "Date Added column"
        case .created: "Date Created column"
        case .modified: "Date Modified column"
        case .lastOpened: "Date Last Opened column"
        }
    }

    var sortKey: SortKey {
        switch self {
        case .name: .name
        case .kind: .kind
        case .size: .size
        case .version: .version
        case .comments: .comments
        case .dateAdded: .dateAdded
        case .created: .creationDate
        case .modified: .modificationDate
        case .lastOpened: .lastOpenedDate
        }
    }

    /// The name column is the row's identity, so it can't be hidden.
    var canHide: Bool { self != .name }

    static let defaultSelection: Set<FileColumn> = [.name, .kind, .size, .modified]

    /// Reads the stored comma-separated list; Name is added back if the stored value lacks it.
    static func selection(from stored: String) -> Set<FileColumn> {
        let parsed = stored.split(separator: ",").compactMap { FileColumn(rawValue: String($0)) }
        return Set(parsed).union([.name])
    }

    static func stored(from selection: Set<FileColumn>) -> String {
        allCases.filter(selection.contains).map(\.rawValue).joined(separator: ",")
    }
}

enum FileTableKeyCommand {
    case rename, delete, open, enclosingFolder
}

/// What the list does with user actions; the Files and Remote panes supply their own.
struct FileTableActions {
    var open: () -> Void
    var rename: (_ id: FileItem.ID, _ newName: String) -> Void
    var buildMenu: (NSMenu) -> Void
    var keyFocusChanged: (Bool) -> Void = { _ in }
    var keyCommand: (FileTableKeyCommand) -> Bool = { _ in false }
    /// Shows or hides a column from the header's right-click menu.
    var toggleColumn: (FileColumn) -> Void = { _ in }
    /// What a dragged row puts on the pasteboard; `nil` means the row can't be dragged.
    var pasteboardWriter: (FileItem) -> (any NSPasteboardWriting)? = { _ in nil }
    /// Pasteboard types the list accepts as drops.
    var dropTypes: [NSPasteboard.PasteboardType] = []
    /// The operation a drop would perform; `folder` is the folder row under the pointer, or `nil` for the
    /// folder the list shows.
    var validateDrop: (_ info: any NSDraggingInfo, _ folder: FileItem?) -> NSDragOperation = { _, _ in [] }
    var acceptDrop: (_ info: any NSDraggingInfo, _ folder: FileItem?) -> Bool = { _, _ in false }
    var icon: (FileItem) -> NSImage = { item in
        item.url.isFileURL
            ? NSWorkspace.shared.icon(forFile: item.url.path(percentEncoded: false))
            : NSWorkspace.shared.icon(for: item.isDirectory ? .folder : item.contentType.flatMap(UTType.init) ?? .data)
    }
}

/// A file list as a native `NSTableView`: accent-colored selection in both panes, Finder icons,
/// sortable columns, type-to-select, inline rename and fast scrolling through large folders.
struct FileTableView: NSViewRepresentable {
    @Environment(\.themePalette) private var palette
    let model: any FileTableModel
    let actions: FileTableActions
    let visibleColumns: Set<FileColumn>
    let rowHeight: CGFloat
    let fontSize: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, actions: actions)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = KeyTableView()
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for column in FileColumn.allCases {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tableColumn.title = column.title
            tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue, ascending: true)
            switch column {
            case .name: tableColumn.width = 260; tableColumn.minWidth = 120
            case .size: tableColumn.width = 80; tableColumn.minWidth = 50
            case .kind: tableColumn.width = 120; tableColumn.minWidth = 60
            case .version: tableColumn.width = 70; tableColumn.minWidth = 50
            case .comments: tableColumn.width = 140; tableColumn.minWidth = 60
            case .dateAdded, .created, .modified, .lastOpened:
                tableColumn.width = 150; tableColumn.minWidth = 90
            }
            table.addTableColumn(tableColumn)
        }
        let coordinator = context.coordinator
        // Right-clicking a heading lists every column, like Finder's header menu.
        let headerMenu = HeaderMenuController()
        headerMenu.toggle = { [weak coordinator] column in coordinator?.actions.toggleColumn(column) }
        let menu = NSMenu()
        menu.delegate = headerMenu
        table.headerView?.menu = menu
        coordinator.headerMenu = headerMenu
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.openClicked(_:))
        table.menu = coordinator.contextMenu
        table.onKeyFocusChange = { [weak coordinator] focused in coordinator?.actions.keyFocusChanged(focused) }
        table.onKeyCommand = { [weak coordinator] command in coordinator?.actions.keyCommand(command) ?? false }
        table.registerForDraggedTypes(actions.dropTypes)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        table.draggingDestinationFeedbackStyle = .regular
        coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.actions = actions
        context.coordinator.update(visibleColumns: visibleColumns, rowHeight: rowHeight, fontSize: fontSize, palette: palette)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
        let model: any FileTableModel
        var actions: FileTableActions
        weak var table: KeyTableView?
        private(set) lazy var contextMenu: NSMenu = {
            let menu = NSMenu()
            menu.delegate = self
            return menu
        }()

        private var items: [FileItem] = []
        private var fontSize: CGFloat = 13
        private var palette: ThemePalette?
        private var isSyncingSelection = false
        private var editingURL: URL?
        /// Kept alive here: the table's header view holds the menu, but a menu does not retain its delegate.
        var headerMenu: HeaderMenuController?

        private var panel: any FileTableModel { model }

        init(model: any FileTableModel, actions: FileTableActions) {
            self.model = model
            self.actions = actions
        }

        // MARK: SwiftUI → table

        func update(visibleColumns: Set<FileColumn>, rowHeight: CGFloat, fontSize: CGFloat, palette: ThemePalette?) {
            guard let table else { return }
            headerMenu?.visibleColumns = visibleColumns
            for column in table.tableColumns {
                guard let kind = FileColumn(rawValue: column.identifier.rawValue) else { continue }
                column.isHidden = kind != .name && !visibleColumns.contains(kind)
            }
            table.rowHeight = rowHeight
            let fontChanged = fontSize != self.fontSize
            self.fontSize = fontSize
            let themeChanged = palette != self.palette
            if themeChanged {
                self.palette = palette
                // A themed list draws its own row stripes (see `rowViewForRow`).
                table.usesAlternatingRowBackgroundColors = palette == nil
                table.backgroundColor = palette?.background.nsColor ?? .controlBackgroundColor
                table.enclosingScrollView?.backgroundColor = table.backgroundColor
            }
            if panel.items != items || fontChanged || themeChanged {
                items = panel.items
                table.reloadData()
            }
            let sort = NSSortDescriptor(key: FileColumn.allCases.first { $0.sortKey == panel.options.sortKey }?.rawValue ?? "name",
                                        ascending: panel.options.ascending)
            // Results listed best match first show no column as sorted; clicking one sorts by it.
            let wanted = panel.sortsByRelevance ? [] : [sort]
            if table.sortDescriptors != wanted { table.sortDescriptors = wanted }
            syncSelection()
            if let renaming = panel.renamingID, editingURL == nil {
                // Wait for the reload that brings in a new folder before editing it.
                DispatchQueue.main.async { [weak self] in self?.beginEditing(renaming) }
            }
        }

        private func syncSelection() {
            guard let table else { return }
            let wanted = IndexSet(items.indices.filter { panel.selection.contains(items[$0].url) })
            guard wanted != table.selectedRowIndexes else { return }
            isSyncingSelection = true
            table.selectRowIndexes(wanted, byExtendingSelection: false)
            if let first = wanted.first { table.scrollRowToVisible(first) }
            isSyncingSelection = false
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = FileColumn(rawValue: tableColumn.identifier.rawValue) else { return nil }
            let item = items[row]
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? FileCellView ?? makeCell(for: column)
            cell.textField?.font = .systemFont(ofSize: fontSize)
            cell.setColors(
                normal: column == .name ? palette?.text.nsColor ?? .labelColor : palette?.secondaryText.nsColor ?? .secondaryLabelColor,
                selected: palette?.selectionText.nsColor
            )
            switch column {
            case .name:
                cell.textField?.stringValue = item.name
                cell.imageView?.image = actions.icon(item)
            case .size:
                cell.textField?.stringValue = item.formattedSize
                cell.textField?.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
            case .kind:
                cell.textField?.stringValue = item.kindDescription
            case .version:
                cell.textField?.stringValue = item.formattedVersion
            case .comments:
                cell.textField?.stringValue = item.formattedComments
            case .dateAdded:
                cell.textField?.stringValue = item.formattedDateAdded
            case .created:
                cell.textField?.stringValue = item.formattedCreationDate
            case .modified:
                cell.textField?.stringValue = item.formattedDate
            case .lastOpened:
                cell.textField?.stringValue = item.formattedLastOpened
            }
            return cell
        }

        private func makeCell(for column: FileColumn) -> FileCellView {
            let cell = FileCellView()
            cell.identifier = NSUserInterfaceItemIdentifier(column.rawValue)
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingMiddle
            text.translatesAutoresizingMaskIntoConstraints = false
            if column == .size { text.alignment = .right }
            cell.addSubview(text)
            cell.textField = text
            var constraints = [
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            ]
            if column == .name {
                let image = NSImageView()
                image.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(image)
                cell.imageView = image
                constraints += [
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    image.widthAnchor.constraint(equalToConstant: 16),
                    image.heightAnchor.constraint(equalToConstant: 16),
                    text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                ]
            } else {
                constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2))
            }
            NSLayoutConstraint.activate(constraints)
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = FileTableRowView()
            view.selectionColor = palette?.accent.nsColor
            if let palette, !row.isMultiple(of: 2) { view.stripeColor = palette.alternateRow.nsColor }
            return view
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            items[row].name
        }

        // MARK: Table → SwiftUI

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let table else { return }
            panel.selection = Set(table.selectedRowIndexes.compactMap { $0 < items.count ? items[$0].url : nil })
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let descriptor = tableView.sortDescriptors.first,
                  let column = descriptor.key.flatMap(FileColumn.init(rawValue:)) else { return }
            if panel.sortsByRelevance || panel.options.sortKey != column.sortKey || panel.options.ascending != descriptor.ascending {
                panel.sortByColumn()
                panel.options.sortKey = column.sortKey
                panel.options.ascending = descriptor.ascending
            }
        }

        // MARK: Drag and drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            row < items.count ? actions.pasteboardWriter(items[row]) : nil
        }

        func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            let folder = dropFolder(info, row: row, operation: dropOperation)
            let operation = actions.validateDrop(info, folder)
            if folder == nil || operation.isEmpty {
                // Between rows or on a file: the drop goes into the folder the list shows.
                tableView.setDropRow(-1, dropOperation: .on)
                return folder == nil ? operation : actions.validateDrop(info, nil)
            }
            return operation
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            actions.acceptDrop(info, dropFolder(info, row: row, operation: dropOperation))
        }

        /// A folder row the pointer is over, unless it is one of the rows being dragged.
        private func dropFolder(_ info: any NSDraggingInfo, row: Int, operation: NSTableView.DropOperation) -> FileItem? {
            guard operation == .on, row >= 0, row < items.count, items[row].isNavigable else { return nil }
            if (info.draggingSource as? NSTableView) === table, table?.selectedRowIndexes.contains(row) == true { return nil }
            return items[row]
        }

        @objc func openClicked(_ sender: Any?) {
            guard let table, table.clickedRow >= 0 else { return }
            actions.open()
        }

        // MARK: Inline rename

        private func beginEditing(_ url: URL) {
            guard let table, editingURL == nil, let row = items.firstIndex(where: { $0.url == url }) else {
                if panel.renamingID == url, !items.contains(where: { $0.url == url }) { return }
                panel.renamingID = nil
                return
            }
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier(FileColumn.name.rawValue))
            guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
                  let field = cell.textField else { return }
            editingURL = url
            table.scrollRowToVisible(row)
            field.isEditable = true
            field.delegate = self
            table.window?.makeFirstResponder(field)
            // Select the name without its extension, like Finder.
            if let editor = field.currentEditor() {
                let name = field.stringValue as NSString
                let length = items[row].isDirectory || name.pathExtension.isEmpty ? name.length : name.deletingPathExtension.count
                editor.selectedRange = NSRange(location: 0, length: length)
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, let url = editingURL else { return }
            let movement = notification.userInfo?["NSTextMovement"] as? Int
            let newName = field.stringValue
            field.isEditable = false
            field.delegate = nil
            editingURL = nil
            panel.renamingID = nil
            table?.window?.makeFirstResponder(table)
            let oldName = items.first { $0.url == url }?.name ?? url.lastPathComponent
            if movement == NSTextMovement.cancel.rawValue || newName == oldName || newName.isEmpty {
                field.stringValue = oldName
            } else {
                actions.rename(url, newName)
            }
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            actions.buildMenu(menu)
        }
    }
}

extension NSMenu {
    /// Adds a closure-backed item with an SF Symbol.
    func addItem(_ title: String, symbol: String, enabled: Bool = true, action: @escaping () -> Void) {
        let item = ClosureMenuItem(title: title, action: action)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.isEnabled = enabled
        addItem(item)
    }
}

/// The header's right-click menu: every column with a checkmark, Name locked on.
@MainActor
final class HeaderMenuController: NSObject, NSMenuDelegate {
    var visibleColumns: Set<FileColumn> = []
    var toggle: (FileColumn) -> Void = { _ in }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for column in FileColumn.allCases {
            let item = ClosureMenuItem(title: column.title) { [weak self] in self?.toggle(column) }
            item.state = visibleColumns.contains(column) ? .on : .off
            item.isEnabled = column.canHide
            menu.addItem(item)
        }
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
