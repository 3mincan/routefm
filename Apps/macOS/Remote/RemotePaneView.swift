import RemoteCore
import SwiftUI

/// Remote mode: pick a saved server, then browse it with the same list as Files.
struct RemotePaneView: View {
    @Environment(AppModel.self) private var model
    @Bindable var pane: PaneModel
    let otherPane: PaneModel
    @State private var connecting: RemoteConnection.ID?
    @State private var error: String?

    var body: some View {
        Group {
            if let remote = pane.remote {
                RemoteBrowserView(pane: pane, remote: remote, otherPane: otherPane)
            } else {
                ConnectionListView(connecting: connecting, onConnect: connect)
            }
        }
        .alert("Cannot Connect", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
        } message: {
            Text(error ?? "")
        }
    }

    private func connect(_ connection: RemoteConnection) {
        connecting = connection.id
        Task {
            defer { connecting = nil }
            do {
                let source = try await model.remoteConnections.connect(connection)
                let saved = model.remoteConnections.all.first { $0.id == connection.id } ?? connection
                pane.remote = RemotePanelModel(connection: saved, source: source)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
