import FileCore
import RemoteCore
import SwiftUI

/// The start of every browse column: RouteFM's own folder, folders added from Files, and servers.
struct LocationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(BrowserModel.self) private var browser
    @Environment(\.themePalette) private var palette
    @State private var isPickingFolder = false
    @State private var editing: RemoteConnection?

    /// RouteFM's Documents folder, shown in the Files app under On My iPhone.
    static let deviceFolder = URL.documentsDirectory

    var body: some View {
        List {
            Section("On This Device") {
                NavigationLink(value: BrowseRoute.local(Self.deviceFolder)) {
                    Label("RouteFM", systemImage: "iphone")
                }
            }
            Section {
                ForEach(model.locations) { location in
                    NavigationLink(value: BrowseRoute.local(location.url)) {
                        Label(location.url.lastPathComponent, systemImage: "folder")
                    }
                }
                .onDelete { offsets in
                    for url in offsets.map({ model.locations[$0].url }) { model.revokeAccess(to: url) }
                }
                Button("Add Folder…", systemImage: "folder.badge.plus") { isPickingFolder = true }
            } header: {
                Text("Folders")
            } footer: {
                Text("Add folders from iCloud Drive, other apps or a USB drive.")
            }
            Section("Servers") {
                ForEach(model.remoteConnections.all) { connection in
                    NavigationLink(value: BrowseRoute.remote(server: connection.id, path: "")) {
                        Label {
                            VStack(alignment: .leading) {
                                Text(connection.name)
                                Text(connection.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "server.rack")
                        }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            browser.sessions.forget(connection.id)
                            model.remoteConnections.remove(connection)
                        }
                        Button("Edit…", systemImage: "pencil") { editing = connection }
                    }
                    .contextMenu {
                        Button("Edit…", systemImage: "pencil") { editing = connection }
                    }
                }
                Button("New Server…", systemImage: "plus") {
                    editing = RemoteConnection(name: "", kind: .sftp)
                }
            }
        }
        .themedList(palette)
        .navigationTitle("RouteFM")
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                model.grantAccess(to: url)
            }
        }
        .sheet(item: $editing, onDismiss: { model.remoteConnections.all.forEach { browser.sessions.forget($0.id) } }) { connection in
            ConnectionEditorSheet(connection: connection)
        }
    }
}

extension View {
    /// Lists take the theme's background; the System theme keeps the standard grouped look.
    func themedList(_ palette: ThemePalette?) -> some View {
        scrollContentBackground(palette == nil ? .automatic : .hidden)
            .background(palette?.background.color ?? .clear)
    }
}
