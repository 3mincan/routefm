import FileCore
import RemoteCore
import SwiftUI

/// "Route to…": pick a folder anywhere (this device, added folders, servers), then copy or move there.
struct RouteSheet: View {
    let request: RouteRequest
    @Environment(AppModel.self) private var model
    @Environment(BrowserModel.self) private var browser
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss
    @State private var path: [BrowseRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let suggested = browser.suggestedDestination(for: request, isSplit: sizeClass == .regular) {
                    Section("Other Pane") {
                        NavigationLink(value: suggested) {
                            Label(title(of: suggested), systemImage: "rectangle.split.2x1")
                        }
                    }
                }
                Section("On This Device") {
                    NavigationLink(value: BrowseRoute.local(LocationsView.deviceFolder)) {
                        Label("RouteFM", systemImage: "iphone")
                    }
                }
                if !model.locations.isEmpty {
                    Section("Folders") {
                        ForEach(model.locations) { location in
                            NavigationLink(value: BrowseRoute.local(location.url)) {
                                Label(location.url.lastPathComponent, systemImage: "folder")
                            }
                        }
                    }
                }
                if !model.remoteConnections.all.isEmpty {
                    Section("Servers") {
                        ForEach(model.remoteConnections.all) { connection in
                            NavigationLink(value: BrowseRoute.remote(server: connection.id, path: "")) {
                                Label(connection.name, systemImage: "server.rack")
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "Route \(request.items.count) Items"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: BrowseRoute.self) { route in
                DestinationFolderView(route: route, request: request) { mode in
                    browser.transfers.route(request.items, from: request.source, to: route, mode: mode)
                    dismiss()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
        }
    }

    private func title(of route: BrowseRoute) -> String {
        switch route {
        case .local(let url): url == LocationsView.deviceFolder ? "RouteFM" : url.lastPathComponent
        case .remote(let id, let path):
            path.isEmpty ? browser.sessions.connection(id)?.name ?? "" : RemotePath.name(of: path)
        }
    }
}

/// One folder while choosing a destination: shows only its subfolders, with Copy Here / Move Here.
private struct DestinationFolderView: View {
    let route: BrowseRoute
    let request: RouteRequest
    let onRoute: (RouteTransfer.Mode) -> Void
    @Environment(BrowserModel.self) private var browser
    @State private var folders: [(name: String, route: BrowseRoute)] = []
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        List(folders, id: \.route) { folder in
            NavigationLink(value: folder.route) {
                Label(folder.name, systemImage: "folder")
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if let error {
                ContentUnavailableView("Cannot Open Folder", systemImage: "exclamationmark.triangle", description: Text(error))
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Move Here") { onRoute(.move) }
                    .disabled(isSource || error != nil)
                Spacer()
                Button("Copy Here") { onRoute(.copy) }
                    .buttonStyle(.borderedProminent)
                    .disabled(error != nil)
            }
        }
        .task { await load() }
    }

    /// Moving items into the folder they're already in does nothing.
    private var isSource: Bool { route == request.source }

    private var title: String {
        switch route {
        case .local(let url): url == LocationsView.deviceFolder ? "RouteFM" : url.lastPathComponent
        case .remote(let id, let path): path.isEmpty ? browser.sessions.connection(id)?.name ?? "" : RemotePath.name(of: path)
        }
    }

    private func load() async {
        defer { isLoading = false }
        do {
            switch route {
            case .local(let url):
                let items = try await DirectoryLister().contents(of: url, options: ListingOptions())
                folders = items.filter(\.isNavigable).map { ($0.name, BrowseRoute.local($0.url)) }
            case .remote(let id, let path):
                let source = try await browser.sessions.source(for: id)
                let items = try await source.list(path.isEmpty ? source.rootPath : path)
                folders = items.filter { $0.isDirectory && !$0.name.hasPrefix(".") }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    .map { ($0.name, BrowseRoute.remote(server: id, path: $0.path)) }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
