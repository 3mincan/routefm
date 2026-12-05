import AICore
import FileCore
import QuickLook
import RemoteCore
import SwiftUI

/// A folder on a saved server: connects on first use (the connection is shared), then works like a
/// local folder. Deletions are permanent, so they ask first.
struct RemoteFolderView: View {
    let server: UUID
    let path: String
    let column: BrowseColumn
    @Environment(BrowserModel.self) private var browser
    @State private var remote: RemotePanelModel?
    @State private var connectError: String?

    var body: some View {
        Group {
            if let remote {
                RemoteFolderList(remote: remote, column: column)
            } else if let connectError {
                ContentUnavailableView {
                    Label("Cannot Connect", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(connectError)
                } actions: {
                    Button("Try Again") { Task { await connect() } }
                }
            } else {
                ProgressView("Connecting…")
            }
        }
        .navigationTitle(path.isEmpty ? browser.sessions.connection(server)?.name ?? "" : RemotePath.name(of: path))
        .task { if remote == nil { await connect() } }
    }

    private func connect() async {
        connectError = nil
        guard let connection = browser.sessions.connection(server) else {
            connectError = RemoteError.notFound.localizedDescription
            return
        }
        do {
            let source = try await browser.sessions.source(for: server)
            remote = RemotePanelModel(connection: connection, source: source, path: path.isEmpty ? nil : path)
        } catch {
            connectError = error.localizedDescription
        }
    }
}

private struct RemoteFolderList: View {
    @Bindable var remote: RemotePanelModel
    let column: BrowseColumn
    @Environment(BrowserModel.self) private var browser
    @Environment(\.themePalette) private var palette
    @Environment(\.undoManager) private var undoManager
    @State private var editMode = EditMode.inactive
    @State private var preview: URL?
    @State private var previews: [URL] = []
    @State private var renaming: RemoteItem?
    @State private var newName = ""
    @State private var deleting: [RemoteItem] = []
    @State private var isAIVisible = false
    @State private var command = ""
    @State private var assistant = RemoteAICommandModel()

    private var route: BrowseRoute { .remote(server: remote.connection.id, path: remote.path) }

    var body: some View {
        List(selection: $remote.selection) {
            ForEach(remote.items) { item in
                row(item)
            }
        }
        .themedList(palette)
        .environment(\.editMode, $editMode)
        .toolbar { toolbar }
        .refreshable { remote.reload() }
        .overlay {
            if let error = remote.error {
                ContentUnavailableView("Cannot Open Folder", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if remote.isLoading, remote.items.isEmpty {
                ProgressView()
            } else if remote.items.isEmpty {
                ContentUnavailableView("Empty Folder", systemImage: "folder")
            }
        }
        .overlay(alignment: .bottom) {
            if let transfer = remote.transfer {
                TransferBadge(title: transfer.title, done: transfer.done, total: transfer.total, onStop: remote.cancelTransfer)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isAIVisible {
                AICommandField(
                    command: $command,
                    phase: assistant.phase,
                    scope: String(localized: "Scope: \(remote.connection.name): \(remote.displayPath) · \(remote.items.count) items"),
                    placeholder: "e.g. “Put the PDFs in a Documents folder”",
                    onRun: { assistant.run(command, remote: remote) },
                    onStop: assistant.cancel,
                    onClose: { isAIVisible = false }
                )
            }
        }
        .quickLookPreview($preview, in: previews)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty, let source = files.first?.deletingLastPathComponent() else { return false }
            browser.transfers.route(files.map(RouteItem.local), from: .local(source), to: route, mode: .copy)
            return true
        }
        .onChange(of: assistant.highlighted) { _, paths in
            guard let paths else { return }
            remote.selection = Set(remote.items.filter { remote.remoteItem(for: $0.id).map { paths.contains($0.path) } ?? false }.map(\.id))
            if !remote.selection.isEmpty { editMode = .active }
        }
        .sheet(item: $assistant.review) { review in
            RemotePlanReviewView(plan: review.plan, serverName: remote.connection.name) { steps in
                assistant.apply(steps, items: review.items, on: remote, undoManager: undoManager) { command = "" }
            }
        }
        .alert("Rename", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $newName)
                .plainField()
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let renaming, let row = remote.items.first(where: { remote.remoteItem(for: $0.id) == renaming }) {
                    remote.rename(row.id, to: newName)
                }
            }
        }
        .confirmationDialog(deleteTitle, isPresented: Binding { !deleting.isEmpty } set: { if !$0 { deleting = [] } }, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                remote.delete(deleting)
                editMode = .inactive
            }
        } message: {
            Text("Servers have no Trash: this can’t be undone.")
        }
        .alert("Something Went Wrong", isPresented: Binding { remote.failure != nil } set: { if !$0 { remote.failure = nil } }) {
        } message: {
            Text(remote.failure ?? "")
        }
        .onChange(of: browser.transfers.generation) { remote.reload() }
    }

    // MARK: Rows

    @ViewBuilder private func row(_ row: FileItem) -> some View {
        let item = remote.remoteItem(for: row.id)
        Group {
            if let item, item.isDirectory {
                NavigationLink(value: BrowseRoute.remote(server: remote.connection.id, path: item.path)) { FileRow(item: row) }
            } else {
                Button { if let item { open([item]) } } label: { FileRow(item: row) }
                    .foregroundStyle(.primary)
            }
        }
        .contextMenu { if let item { menu(for: [item]) } }
        .swipeActions {
            if let item {
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = [item] }
                Button("Route to…", systemImage: "arrow.triangle.branch") { routeItems([item]) }
                    .tint(.accentColor)
            }
        }
    }

    @ViewBuilder private func menu(for items: [RemoteItem]) -> some View {
        Button("Route to…", systemImage: "arrow.triangle.branch") { routeItems(items) }
        if items.count == 1, let item = items.first {
            Button("Rename", systemImage: "pencil") {
                newName = item.name
                renaming = item
            }
            Button("Copy Path", systemImage: "link") { UIPasteboard.general.string = item.path }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = items }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Ask AI", systemImage: "sparkles") { isAIVisible.toggle() }
            Menu("More", systemImage: "ellipsis") {
                Button("Select", systemImage: "checkmark.circle") { editMode = .active }
                Button("New Folder", systemImage: "folder.badge.plus", action: remote.newFolder)
                Divider()
                SortMenu(options: $remote.options)
            }
        }
        if editMode.isEditing {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") {
                    editMode = .inactive
                    remote.selection = []
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                let items = remote.selectedRemoteItems
                Button("Route to…", systemImage: "arrow.triangle.branch") { routeItems(items) }
                    .disabled(items.isEmpty)
                Spacer()
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = items }
                    .disabled(items.isEmpty)
            }
        }
    }

    private var deleteTitle: String {
        deleting.count == 1
            ? String(localized: "Delete “\(deleting[0].name)” from \(remote.connection.name)?")
            : String(localized: "Delete \(deleting.count) items from \(remote.connection.name)?")
    }

    // MARK: Actions

    private func routeItems(_ items: [RemoteItem]) {
        guard !items.isEmpty else { return }
        browser.routing = RouteRequest(items: items.map(RouteItem.remote), source: route, column: column)
    }

    /// Files are downloaded to a cache, then previewed.
    private func open(_ items: [RemoteItem]) {
        let remote = remote
        remote.run(String(localized: "Opening"), count: items.count) { _ in
            let urls = try await remote.cachedCopies(of: items)
            previews = urls
            preview = urls.first
        }
    }
}

/// Progress of a running transfer, with a Stop button.
struct TransferBadge: View {
    let title: String
    let done: Int
    let total: Int
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .frame(width: 100)
            Text("\(title) \(done)/\(total)")
                .font(.callout)
                .monospacedDigit()
            Button("Stop", systemImage: "stop.circle.fill", action: onStop)
                .labelStyle(.iconOnly)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        .padding()
    }
}
