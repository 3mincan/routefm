import AppKit
import FileCore
import UniformTypeIdentifiers

/// Finder's right-click menu for selected files, in Finder's order: Open, Open With ▸, Move to Trash,
/// Get Info, Rename, Compress, Duplicate, Make Alias, Quick Look, Copy (⌥ Copy as Pathname), Share ▸, Tags ▸.
@MainActor
enum FinderContextMenu {
    static func addItems(to menu: NSMenu, for urls: [URL], commands: FileCommandTarget) {
        guard !urls.isEmpty else { return }
        menu.addItem(String(localized: "Open"), symbol: "arrow.up.forward.app") { commands.open() }
        menu.addItem(openWithItem(for: urls, commands: commands))
        menu.addItem(.separator())
        menu.addItem(String(localized: "Move to Trash"), symbol: "trash") { commands.moveToTrash() }
        menu.addItem(.separator())
        menu.addItem(String(localized: "Get Info"), symbol: "info.circle") { commands.getInfo() }
        menu.addItem(String(localized: "Rename"), symbol: "pencil", enabled: urls.count == 1) { commands.beginRename() }
        menu.addItem(String(localized: "Compress"), symbol: "doc.zipper") { commands.compress() }
        menu.addItem(String(localized: "Duplicate"), symbol: "plus.square.on.square") { commands.duplicate() }
        menu.addItem(String(localized: "Make Alias"), symbol: "arrowshape.turn.up.right") { commands.makeAlias() }
        menu.addItem(String(localized: "Quick Look"), symbol: "eye") { commands.togglePreview() }
        if urls.count > 1 {
            menu.addItem(String(localized: "New Folder with Selection"), symbol: "folder.badge.plus") { commands.newFolderWithSelection() }
        }
        menu.addItem(.separator())
        menu.addItem(String(localized: "Copy"), symbol: "doc.on.doc") { commands.copyToPasteboard() }
        // Holding ⌥ turns Copy into Copy as Pathname, as in Finder.
        let copyPath = ClosureMenuItem(title: String(localized: "Copy as Pathname")) { commands.copyPaths() }
        copyPath.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
        copyPath.isAlternate = true
        copyPath.keyEquivalentModifierMask = .option
        menu.addItem(copyPath)
        let share = NSSharingServicePicker(items: urls).standardShareMenuItem
        share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        menu.addItem(share)
        menu.addItem(.separator())
        menu.addItem(tagsItem(for: urls, commands: commands))
    }

    // MARK: Open With

    /// The apps that open every selected item: the default one first, then the rest by name, then Other….
    private static func openWithItem(for urls: [URL], commands: FileCommandTarget) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Open With"), action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: nil)
        let submenu = NSMenu()
        let workspace = NSWorkspace.shared
        var common = workspace.urlsForApplications(toOpen: urls[0])
        for url in urls.dropFirst() {
            let apps = Set(workspace.urlsForApplications(toOpen: url).map(\.standardizedFileURL))
            common.removeAll { !apps.contains($0.standardizedFileURL) }
        }
        let defaultApp = workspace.urlForApplication(toOpen: urls[0]).flatMap { app in
            common.first { $0.standardizedFileURL == app.standardizedFileURL }
        }
        if let defaultApp {
            let title = String(localized: "\(appName(defaultApp)) (default)")
            submenu.addItem(appItem(defaultApp, title: title, commands: commands))
            submenu.addItem(.separator())
        }
        var seen = Set<String>()
        let others = common
            .filter { $0.standardizedFileURL != defaultApp?.standardizedFileURL }
            .sorted { appName($0).localizedStandardCompare(appName($1)) == .orderedAscending }
            // The same app installed twice (e.g. a beta) is listed once, at the first path Launch Services gave.
            .filter { seen.insert(Bundle(url: $0)?.bundleIdentifier ?? $0.path).inserted }
        for app in others {
            submenu.addItem(appItem(app, title: appName(app), commands: commands))
        }
        if !others.isEmpty { submenu.addItem(.separator()) }
        submenu.addItem(ClosureMenuItem(title: String(localized: "Other…")) { chooseOtherApp(commands: commands) })
        item.submenu = submenu
        return item
    }

    private static func appItem(_ app: URL, title: String, commands: FileCommandTarget) -> NSMenuItem {
        let item = ClosureMenuItem(title: title) { commands.open(with: app) }
        let icon = NSWorkspace.shared.icon(forFile: app.path(percentEncoded: false))
        icon.size = NSSize(width: 16, height: 16)
        item.image = icon
        return item
    }

    private static func appName(_ app: URL) -> String {
        let name = FileManager.default.displayName(atPath: app.path(percentEncoded: false))
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private static func chooseOtherApp(commands: FileCommandTarget) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Open")
        guard panel.runModal() == .OK, let app = panel.url else { return }
        commands.open(with: app)
    }

    // MARK: Tags

    /// Finder's seven colour tags, named in the user's language; ticked when every selected item has the tag.
    private static func tagsItem(for urls: [URL], commands: FileCommandTarget) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Tags"), action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "tag", accessibilityDescription: nil)
        let submenu = NSMenu()
        let labels = NSWorkspace.shared.fileLabels
        let colors = NSWorkspace.shared.fileLabelColors
        let itemTags = urls.map { Set((try? FileOperations.readTags(of: $0)) ?? []) }
        // Finder's order: Red, Orange, Yellow, Green, Blue, Purple, Grey (the list's indices; 0 is "None").
        for index in [6, 7, 5, 2, 4, 3, 1] where index < labels.count && index < colors.count {
            let name = labels[index]
            let tagItem = ClosureMenuItem(title: name) { commands.toggleTag(name) }
            tagItem.image = dot(colors[index])
            tagItem.state = itemTags.allSatisfy { $0.contains(name) } ? .on : .off
            submenu.addItem(tagItem)
        }
        item.submenu = submenu
        return item
    }

    private static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }
}
