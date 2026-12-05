import FileCore
import SwiftUI

/// File list with an optional Quick Look preview on its right side.
struct FilePaneView: View {
    @Environment(AppModel.self) private var model
    @Bindable var pane: PaneModel
    /// "Open Folder…" shows its title only in full screen; in a window it is an icon, so the toolbar stays on one line.
    @State private var isFullScreen = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if pane.isSearchVisible {
                Divider()
                SearchOptionsBar(pane: pane)
            }
            if pane.files.isShowingResults {
                Divider()
                AIResultsBar(pane: pane)
            }
            Divider()
            HStack(spacing: 0) {
                if pane.isSidebarVisible {
                    FileSidebar(pane: pane)
                        .frame(width: pane.sidebarWidth)
                    SidebarResizeHandle(width: $pane.sidebarWidth)
                }
                listArea
            }
        }
    }

    /// The list with its preview and AI bar, or the access prompt when macOS withholds the folder.
    @ViewBuilder private var listArea: some View {
        if pane.files.needsAccess, let directory = pane.files.directory {
                ContentUnavailableView {
                    Label("Allow Access to “\(directory.lastPathComponent)”", systemImage: "lock.open")
                } description: {
                    Text("macOS asks once before RouteFM can show this folder. Click Allow Access in the next window; RouteFM remembers it.")
                } actions: {
                    Button("Allow Access…") { model.pickFolder(startingAt: directory, opensFolder: false) }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxHeight: .infinity)
            } else {
                // A VStack of its own: listArea sits in the sidebar's HStack, which would otherwise put
                // the AI bar beside the list instead of under it.
                VStack(spacing: 0) {
                    ResizableSplit(
                        fraction: $pane.previewSplit,
                        showsTrailing: pane.isPreviewVisible,
                        defaultFraction: PaneModel.defaultPreviewSplit
                    ) {
                        FileListView(pane: pane)
                    } trailing: {
                        FilePreviewView(item: pane.files.focusedItem)
                    }
                    if pane.isAICommandVisible {
                        Divider()
                        AICommandBar(pane: pane)
                    }
                }
            }
    }

    private var toolbar: some View {
        toolbarContent
            .sheet(isPresented: $pane.isGoingToFolder) {
                GoToFolderSheet { url in pane.files.open(url) }
            }
            .sheet(isPresented: Binding(
                get: { pane.uninstallingApp != nil },
                set: { if !$0 { pane.uninstallingApp = nil } }
            )) {
                if let app = pane.uninstallingApp {
                    AppUninstallSheet(appURL: app) { urls in
                        FileCommandTarget(pane: pane, undoManager: NSApp.mainWindow?.undoManager, remoteClipboard: model.remoteClipboard)
                            .uninstall(urls)
                    }
                }
            }
    }

    private var toolbarContent: some View {
        HStack(spacing: 12) {
            Button("Back", systemImage: "chevron.left", action: pane.files.goBack)
                .disabled(!pane.files.canGoBack)
                .help("Back (⌘[)")
            Button("Forward", systemImage: "chevron.right", action: pane.files.goForward)
                .disabled(!pane.files.canGoForward)
                .help("Forward (⌘])")
            Button("Up", systemImage: "arrow.up", action: pane.files.goUp)
                .disabled(!pane.files.canGoUp)
                .help("Enclosing Folder (⌘↑)")
            Button("Home", systemImage: "house") { pane.files.open(UserDirectories.home) }
                .help("Home (⇧⌘H)")
            Button("Sidebar", systemImage: "sidebar.left") { pane.isSidebarVisible.toggle() }
                .help("Show Sidebar")
            Menu {
                ForEach(model.locations) { location in
                    Button(location.url.lastPathComponent, systemImage: "folder") {
                        pane.files.open(location.url)
                    }
                }
                if !model.locations.isEmpty {
                    Divider()
                    Menu("Remove Access") {
                        ForEach(model.locations) { location in
                            Button(location.url.lastPathComponent) { model.revokeAccess(to: location.url) }
                        }
                    }
                }
            } label: {
                Label("Locations", systemImage: "externaldrive")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(model.locations.isEmpty)
            .help("Locations")
            Text(Self.displayPath(of: pane.files.directory))
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(.secondary)
            Spacer()
            SearchField(pane: pane)
                .frame(minWidth: 120, maxWidth: 200)
            Button("Open Folder…", systemImage: "folder.badge.plus") { model.pickFolder(startingAt: pane.files.directory) }
                .labelStyle(TitleWhenLabelStyle(showsTitle: isFullScreen))
                .lineLimit(1)
                .fixedSize()
                .font(.callout.weight(.semibold))
                .help("Open a folder in this pane (⌥⌘O)")
            Toggle("Hidden Files", systemImage: "eye", isOn: Bindable(pane.files).options.showsHiddenFiles)
                .help("Show Hidden Files (⇧⌘.)")
            Toggle("Preview", systemImage: "sidebar.right", isOn: $pane.isPreviewVisible)
                .help("Preview (Space)")
        }
        .paneToolbarStyle()
        .background(FullScreenObserver(isFullScreen: $isFullScreen))
    }

    private static func displayPath(of directory: URL?) -> String {
        let path = directory?.path(percentEncoded: false) ?? ""
        #if DEBUG
        return ScreenshotMode.displayPath(path)
        #else
        return path
        #endif
    }
}

/// The pane's search field, always in the toolbar: typing starts a search, ⌘F puts the cursor in it.
private struct SearchField: View {
    @Bindable var pane: PaneModel
    @FocusState private var isFocused: Bool

    private var panel: PanelModel { pane.files }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: Bindable(panel).searchQuery)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit { panel.startSearch() }
                .onExitCommand { close() }
                .onChange(of: panel.searchQuery) { _, query in
                    // Typing starts the search and shows the scope and filters; emptying the field
                    // goes back to the folder's own listing.
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pane.isSearchVisible = false
                        if panel.isSearching { panel.stopSearch() }
                    } else {
                        pane.isSearchVisible = true
                        if !panel.isSearching { panel.startSearch() }
                    }
                }
            if panel.isSearching {
                Button("Close search", systemImage: "xmark.circle.fill") { close() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Close search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: .rect(cornerRadius: 6))
        .onChange(of: pane.isSearchVisible) { _, visible in
            if visible { isFocused = true }
        }
        .onAppear { if pane.isSearchVisible { isFocused = true } }
    }

    private func close() {
        isFocused = false
        pane.isSearchVisible = false
        panel.stopSearch()
    }
}

/// Head of the list when the AI listed items in the pane ("here are the similar photos").
private struct AIResultsBar: View {
    @Bindable var pane: PaneModel

    private var panel: PanelModel { pane.files }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(panel.resultsTitle ?? "")
                .font(.callout)
                .lineLimit(1)
            Text("\(panel.items.count) items")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Close", systemImage: "xmark", action: panel.closeResults)
                .labelStyle(.titleAndIcon)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
    }
}

/// Scope, kind, size and date filters, and progress for the search running above.
private struct SearchOptionsBar: View {
    @Bindable var pane: PaneModel

    private var panel: PanelModel { pane.files }

    var body: some View {
        HStack(spacing: 10) {
            Picker("Search In", selection: Bindable(panel).searchScope) {
                Text("This Folder").tag(SearchScope.folder)
                Text("Everywhere").tag(SearchScope.everywhere)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Search this folder, or every folder the index covers")
            filtersMenu
            status
            Spacer()
            Button("Close search", systemImage: "xmark.circle.fill") { close() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Close search")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .onDisappear { panel.stopSearch() }
    }

    @ViewBuilder private var status: some View {
        if panel.isIndexing {
            ProgressView()
                .controlSize(.small)
            Text("Indexing…")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if panel.isSearching {
            if !panel.isSearchComplete {
                ProgressView()
                    .controlSize(.small)
            }
            Text(panel.isSearchComplete ? String(localized: "\(panel.items.count) results") : String(localized: "Searching…"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var filtersMenu: some View {
        Menu {
            Toggle("Subfolders", isOn: Bindable(panel).searchFilters.searchesSubfolders)
            Divider()
            Picker("Kind", selection: Bindable(panel).searchFilters.kind) {
                ForEach(SearchFilters.Kind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            Picker("Size", selection: Bindable(panel).searchFilters.size) {
                ForEach(SearchFilters.Size.allCases, id: \.self) { size in
                    Text(size.title).tag(size)
                }
            }
            Picker("Date", selection: Bindable(panel).searchFilters.age) {
                ForEach(SearchFilters.Age.allCases, id: \.self) { age in
                    Text(age.title).tag(age)
                }
            }
        } label: {
            Label("Filters", systemImage: "line.3.horizontal.decrease.circle")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Search filters")
    }

    private func close() {
        pane.isSearchVisible = false
        panel.stopSearch()
    }
}

extension SearchFilters.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .any: "Any"
        case .folders: "Folders"
        case .images: "Images"
        case .documents: "Documents"
        case .audio: "Audio"
        case .video: "Video"
        case .archives: "Archives"
        }
    }
}

extension SearchFilters.Size {
    var title: LocalizedStringKey {
        switch self {
        case .any: "Any Size"
        case .underOneMegabyte: "Under 1 MB"
        case .oneToHundredMegabytes: "1–100 MB"
        case .overHundredMegabytes: "Over 100 MB"
        }
    }
}

extension SearchFilters.Age {
    var title: LocalizedStringKey {
        switch self {
        case .any: "Any Date"
        case .today: "Today"
        case .lastSevenDays: "Last 7 Days"
        case .lastThirtyDays: "Last 30 Days"
        case .thisYear: "This Year"
        }
    }
}

struct FileListView: View {
    @Environment(AppModel.self) private var model
    let pane: PaneModel
    @AppStorage(SettingsKey.density) private var density = ListDensity.regular
    @AppStorage(SettingsKey.textSize) private var textSize = TextSize.medium
    @AppStorage(SettingsKey.columns) private var columns = FileColumn.stored(from: FileColumn.defaultSelection)

    var body: some View {
        FileTableView(
            model: pane.files,
            actions: actions,
            visibleColumns: visibleColumns,
            rowHeight: density == .compact ? 18 : 24,
            fontSize: textSize.pointSize
        )
        .overlay {
            if let error = pane.files.error {
                ContentUnavailableView("Cannot Open Folder", systemImage: "exclamationmark.triangle", description: Text(error))
            }
        }
    }

    private var actions: FileTableActions {
        // Built when the action runs, so it picks up the window's undo manager at that moment.
        var commands: FileCommandTarget {
            FileCommandTarget(pane: pane, undoManager: NSApp.mainWindow?.undoManager, remoteClipboard: model.remoteClipboard)
        }
        let panel = pane.files
        return FileTableActions(
            open: { commands.open() },
            rename: { url, name in commands.rename(url, to: name) },
            buildMenu: { [pane] menu in
                if !panel.selection.isEmpty {
                    FinderContextMenu.addItems(to: menu, for: panel.selectedURLs, commands: commands)
                    if let app = Self.removableApp(in: panel.selection) {
                        menu.addItem(.separator())
                        menu.addItem(String(localized: "Uninstall…"), symbol: "xmark.bin") { pane.uninstallingApp = app }
                    }
                    menu.addItem(.separator())
                }
                menu.addItem(String(localized: "New Folder"), symbol: "folder.badge.plus") { commands.newFolder() }
                if commands.canPaste {
                    menu.addItem(String(localized: "Paste"), symbol: "doc.on.clipboard") { commands.paste() }
                }
                menu.addItem(String(localized: "Ask AI…"), symbol: "sparkles") { pane.isAICommandVisible = true }
                if panel.selection.count == 1, let url = panel.selection.first {
                    menu.addItem(.separator())
                    menu.addItem(String(localized: "Show in Finder"), symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            },
            keyFocusChanged: { [model, pane] focused in
                if focused {
                    model.keyFilePane = pane
                    model.activePanelIsLeft = pane === model.leftPane
                } else if model.keyFilePane === pane {
                    model.keyFilePane = nil
                }
            },
            toggleColumn: { column in toggle(column) },
            pasteboardWriter: { $0.url as NSURL },
            dropTypes: FileDrag.localDropTypes,
            validateDrop: { [model] info, folder in
                guard let target = folder?.url ?? panel.directory else { return [] }
                if model.remoteItems(for: FileDrag.remoteURLs(info)) != nil { return .copy }
                let urls = FileDrag.fileURLs(info)
                if !urls.isEmpty {
                    // Dropping items back into the folder they're in does nothing.
                    let here = target.standardizedFileURL.resolvingSymlinksInPath().path
                    if urls.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path == here }) { return [] }
                    return FileDrag.localOperation(info, sources: urls, into: target)
                }
                return FileDrag.filePromises(info).isEmpty ? [] : .copy
            },
            acceptDrop: { [model, pane] info, folder in
                guard let target = folder?.url ?? panel.directory else { return false }
                if let (remote, items) = model.remoteItems(for: FileDrag.remoteURLs(info)) {
                    remote.download(items, into: target) {
                        panel.reload(selecting: items.map { target.appending(path: $0.name) })
                    }
                    return true
                }
                let urls = FileDrag.fileURLs(info)
                if !urls.isEmpty {
                    let moving = FileDrag.localOperation(info, sources: urls, into: target) == .move
                    commands.drop(urls, into: target, moving: moving) {
                        // A move also changes the pane the items came from.
                        for other in [model.leftPane, model.rightPane] where other !== pane { other.files.reload() }
                    }
                    return true
                }
                let promises = FileDrag.filePromises(info)
                guard !promises.isEmpty else { return false }
                commands.receive(promises, into: target)
                return true
            }
        )
    }

    private var visibleColumns: Set<FileColumn> { FileColumn.selection(from: columns) }

    /// A single selected app that doesn't come with macOS.
    private static func removableApp(in selection: Set<URL>) -> URL? {
        guard selection.count == 1, let url = selection.first, url.pathExtension == "app",
              let bundle = Bundle(url: url) else { return nil }
        let info = AppBundleInfo(url: url, name: url.deletingPathExtension().lastPathComponent, bundleIdentifier: bundle.bundleIdentifier)
        return info.isApple ? nil : url
    }

    /// The header menu and Settings both write here, so the two stay in step.
    private func toggle(_ column: FileColumn) {
        guard column.canHide else { return }
        var next = visibleColumns
        if next.contains(column) { next.remove(column) } else { next.insert(column) }
        columns = FileColumn.stored(from: next)
    }
}
