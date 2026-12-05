import AICore
import FileCore
import QuickLook
import RemoteCore
import SwiftUI

/// A folder on this device: browse, preview, select, rename, trash, share, route, and ask the AI.
struct LocalFolderView: View {
    let url: URL
    let column: BrowseColumn
    @Environment(BrowserModel.self) private var browser
    @Environment(\.themePalette) private var palette
    @Environment(\.undoManager) private var undoManager
    @State private var panel = PanelModel()
    @State private var editMode = EditMode.inactive
    @State private var preview: URL?
    @State private var renaming: FileItem?
    @State private var newName = ""
    @State private var isAIVisible = false
    @State private var command = ""
    @State private var assistant = AICommandModel()
    @State private var failure: String?

    private let operations = FileOperations(trash: AppTrash.standard.trash)

    var body: some View {
        List(selection: $panel.selection) {
            ForEach(panel.items) { item in
                row(item)
            }
        }
        .themedList(palette)
        .environment(\.editMode, $editMode)
        .navigationTitle(url == LocationsView.deviceFolder ? "RouteFM" : url.lastPathComponent)
        .toolbar { toolbar }
        .refreshable { panel.reload() }
        .overlay {
            if let error = panel.error {
                ContentUnavailableView("Cannot Open Folder", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if panel.items.isEmpty {
                ContentUnavailableView("Empty Folder", systemImage: "folder")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isAIVisible {
                AICommandField(
                    command: $command,
                    phase: assistant.phase,
                    scope: scope,
                    placeholder: "e.g. “Move duplicate photos to the Trash”",
                    onRun: { assistant.run(command, in: url, selection: panel.selectedURLs) },
                    onStop: assistant.cancel,
                    onClose: { isAIVisible = false }
                )
            }
        }
        .quickLookPreview($preview, in: panel.items.filter { !$0.isDirectory }.map(\.url))
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty, let source = files.first?.deletingLastPathComponent() else { return false }
            browser.transfers.route(files.map(RouteItem.local), from: .local(source), to: .local(url), mode: .copy)
            return true
        }
        .onChange(of: assistant.highlighted) { _, urls in
            guard let urls else { return }
            let wanted = Set(urls.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
            panel.selection = Set(panel.items.map(\.url).filter { wanted.contains($0.standardizedFileURL.resolvingSymlinksInPath().path) })
            if !panel.selection.isEmpty { editMode = .active }
        }
        .sheet(item: $assistant.review) { review in
            PlanReviewView(plan: review.plan, directory: review.directory) { steps in
                assistant.apply(steps, in: panel, undoManager: undoManager) { command = "" }
            }
        }
        .alert("Rename", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $newName)
                .plainField()
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let renaming { rename(renaming, to: newName) } }
        }
        .alert("Something Went Wrong", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
        } message: {
            Text(failure ?? "")
        }
        .onAppear {
            if panel.directory != url { panel.open(url, recordHistory: false) }
            #if DEBUG
            // Marketing screenshots: the `ai` scene shows the command bar with a typed request, and
            // `plan` the changes proposed for it (only in Downloads, the first column).
            if let scene = ScreenshotScene.current, scene == .ai || scene == .plan,
               url.lastPathComponent == "Downloads", !isAIVisible {
                isAIVisible = true
                let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
                let plan = ScreenshotScene.plan(for: items, in: url)
                guard ScreenshotScene.isMotion else {
                    command = ScreenshotScene.aiRequest
                    if scene == .plan { assistant.review = .init(plan: plan, directory: url) }
                    return
                }
                Task {
                    try? await Task.sleep(for: .seconds(0.8))
                    for character in ScreenshotScene.aiRequest {
                        command.append(character)
                        try? await Task.sleep(for: .milliseconds(45))
                    }
                    guard scene == .plan else { return }
                    try? await Task.sleep(for: .seconds(1))
                    assistant.review = .init(plan: plan, directory: url)
                }
            }
            #endif
        }
        .onChange(of: browser.transfers.generation) { panel.reload() }
    }

    // MARK: Rows

    @ViewBuilder private func row(_ item: FileItem) -> some View {
        Group {
            if item.isNavigable {
                NavigationLink(value: BrowseRoute.local(item.url)) { FileRow(item: item) }
            } else {
                Button { preview = item.url } label: { FileRow(item: item) }
                    .foregroundStyle(.primary)
            }
        }
        .draggable(item.url)
        .contextMenu { menu(for: [item]) }
        .swipeActions {
            Button("Move to Trash", systemImage: "trash", role: .destructive) { trash([item.url]) }
            Button("Route to…", systemImage: "arrow.triangle.branch") { route([item.url]) }
                .tint(.accentColor)
        }
    }

    @ViewBuilder private func menu(for items: [FileItem]) -> some View {
        let urls = items.map(\.url)
        Button("Route to…", systemImage: "arrow.triangle.branch") { route(urls) }
        if items.count == 1, let item = items.first {
            Button("Rename", systemImage: "pencil") {
                newName = item.name
                renaming = item
            }
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { perform { await operations.duplicate(urls) } }
        ShareLink(items: urls) { Label("Share", systemImage: "square.and.arrow.up") }
        Divider()
        Button("Move to Trash", systemImage: "trash", role: .destructive) { trash(urls) }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Ask AI", systemImage: "sparkles") { isAIVisible.toggle() }
            Menu("More", systemImage: "ellipsis") {
                Button("Select", systemImage: "checkmark.circle") { editMode = .active }
                Button("New Folder", systemImage: "folder.badge.plus") { newFolder() }
                Divider()
                SortMenu(options: $panel.options)
            }
        }
        if editMode.isEditing {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") {
                    editMode = .inactive
                    panel.selection = []
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                let urls = panel.selectedURLs
                Button("Route to…", systemImage: "arrow.triangle.branch") { route(urls) }
                    .disabled(urls.isEmpty)
                Spacer()
                ShareLink(items: urls) { Label("Share", systemImage: "square.and.arrow.up") }
                    .disabled(urls.isEmpty)
                Spacer()
                Button("Move to Trash", systemImage: "trash", role: .destructive) { trash(urls) }
                    .disabled(urls.isEmpty)
            }
        }
    }

    private var scope: String {
        let selected = panel.selectedURLs
        return selected.isEmpty
            ? String(localized: "Scope: “\(url.lastPathComponent)” · \(panel.items.count) items")
            : String(localized: "Scope: “\(url.lastPathComponent)” · \(panel.items.count) items, \(selected.count) selected")
    }

    // MARK: Actions

    private func route(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        browser.routing = RouteRequest(items: urls.map(RouteItem.local), source: .local(url), column: column)
    }

    private func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        perform(selects: false) { await operations.moveToTrash(urls) }
        editMode = .inactive
    }

    private func newFolder() {
        perform { await operations.newFolder(in: url) } then: { result in
            if let folder = result.items.first {
                newName = folder.lastPathComponent
                renaming = panel.items.first { $0.url == folder } ?? FileItem(url: folder, name: folder.lastPathComponent, isDirectory: true)
            }
        }
    }

    private func rename(_ item: FileItem, to name: String) {
        renaming = nil
        perform { await operations.rename(item.url, to: name) }
    }

    /// Runs a file operation, reloads, reports failures and registers undo (shake or ⌘Z).
    private func perform(selects: Bool = true, _ operation: @escaping @MainActor () async -> FileOperations.Result,
                         then completion: @escaping @MainActor (FileOperations.Result) -> Void = { _ in }) {
        let panel = panel
        let operations = operations
        let undoManager = undoManager
        Task {
            let result = await operation()
            panel.reload(selecting: selects ? result.items : [])
            completion(result)
            if !result.failures.isEmpty { failure = result.failures.joined(separator: "\n") }
            guard !result.undo.isEmpty else { return }
            undoManager?.registerUndo(withTarget: panel) { panel in
                Task { @MainActor in
                    _ = await operations.undo(result.undo)
                    panel.reload()
                }
            }
        }
    }
}

/// Sort order and hidden files for a folder list.
struct SortMenu: View {
    @Binding var options: ListingOptions

    var body: some View {
        Picker("Sort By", selection: $options.sortKey) {
            Text("Name").tag(SortKey.name)
            Text("Kind").tag(SortKey.kind)
            Text("Size").tag(SortKey.size)
            Text("Date Modified").tag(SortKey.modificationDate)
            Text("Date Created").tag(SortKey.creationDate)
            Text("Date Added").tag(SortKey.dateAdded)
            Text("Date Last Opened").tag(SortKey.lastOpenedDate)
            Text("Version").tag(SortKey.version)
            Text("Comments").tag(SortKey.comments)
        }
        Toggle("Show Hidden Files", isOn: $options.showsHiddenFiles)
    }
}
