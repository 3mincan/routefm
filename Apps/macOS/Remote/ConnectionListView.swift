import RemoteCore
import SwiftUI

/// Saved servers: connect, add, edit, remove.
struct ConnectionListView: View {
    @Environment(AppModel.self) private var model
    let connecting: RemoteConnection.ID?
    let onConnect: (RemoteConnection) -> Void
    @State private var editing: RemoteConnection?
    @State private var selection: RemoteConnection.ID?

    private var connections: [RemoteConnection] { model.remoteConnections.all }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Servers").font(.headline)
                Spacer()
                Button("New Connection…", systemImage: "plus") { editing = RemoteConnection(name: "", kind: .sftp) }
                    .labelStyle(.titleAndIcon)
                    .font(.callout.weight(.semibold))
                    .buttonStyle(.borderless)
            }
            .padding(8)
            Divider()
            if connections.isEmpty {
                ContentUnavailableView {
                    Label("No Servers Yet", systemImage: "network")
                } description: {
                    Text("Add an SFTP server, a WebDAV folder (Nextcloud, Synology, …) or an S3 bucket (AWS, Cloudflare R2, Backblaze B2, MinIO).")
                } actions: {
                    Button("New Connection…") { editing = RemoteConnection(name: "", kind: .sftp) }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxHeight: .infinity)
            } else {
                List(connections, selection: $selection) { connection in
                    HStack {
                        Image(systemName: symbol(connection.kind))
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(connection.name.isEmpty ? connection.summary : connection.name).font(.body.weight(.medium))
                            Text("\(connection.kind.displayName) · \(connection.summary)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if connecting == connection.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Connect") { onConnect(connection) }
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(connection.id)
                    .contextMenu {
                        Button("Connect", systemImage: "arrow.right.circle") { onConnect(connection) }
                        Button("Edit…", systemImage: "pencil") { editing = connection }
                        Divider()
                        Button("Remove", systemImage: "trash", role: .destructive) { model.remoteConnections.remove(connection) }
                    }
                }
                .contextMenu(forSelectionType: RemoteConnection.ID.self) { _ in
                } primaryAction: { ids in
                    if let id = ids.first, let connection = connections.first(where: { $0.id == id }) { onConnect(connection) }
                }
            }
        }
        .sheet(item: $editing) { connection in
            ConnectionEditorSheet(connection: connection)
        }
    }

    private func symbol(_ kind: RemoteConnection.Kind) -> String {
        switch kind {
        case .sftp: "terminal"
        case .webdav: "externaldrive.connected.to.line.below"
        case .s3: "cloud"
        }
    }
}
