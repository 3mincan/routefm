import AICore
import RemoteCore
import SwiftUI

/// AI bar for a Remote pane. Applied plans can be undone with ⌘Z except deletions (no Trash on servers).
struct RemoteAICommandBar: View {
    @Bindable var pane: PaneModel
    let remote: RemotePanelModel
    @State private var command = ""
    @State private var assistant = RemoteAICommandModel()
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        AICommandField(
            command: $command,
            phase: assistant.phase,
            scope: scopeDescription,
            placeholder: "e.g. “Put the PDFs in a Documents folder”",
            onRun: run,
            onStop: assistant.cancel,
            onClose: { pane.isAICommandVisible = false }
        )
        .onChange(of: assistant.highlighted) { _, paths in
            guard let paths else { return }
            remote.selection = Set(remote.items.filter { remote.remoteItem(for: $0.id).map { paths.contains($0.path) } ?? false }.map(\.id))
        }
        .sheet(item: $assistant.review) { review in
            RemotePlanReviewView(plan: review.plan, serverName: remote.connection.name) { steps in
                apply(steps, items: review.items)
            }
        }
    }

    private var scopeDescription: String {
        let selected = remote.selection.count
        return selected == 0
            ? String(localized: "Scope: \(remote.connection.name): \(remote.displayPath) · \(remote.items.count) items")
            : String(localized: "Scope: \(selected) selected items on \(remote.connection.name)")
    }

    private func run() {
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        assistant.run(command, remote: remote)
    }

    private func apply(_ steps: [RemoteAssistant.Step], items: [String: RemoteItem]) {
        assistant.apply(steps, items: items, on: remote, undoManager: undoManager) { command = "" }
    }
}
