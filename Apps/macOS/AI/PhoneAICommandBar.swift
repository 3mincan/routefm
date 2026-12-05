import AICore
import DeviceCore
import SwiftUI

/// AI bar for the Phone pane: picks items to copy into the other pane's folder (nothing on the phone changes).
/// ⌘Z moves the copies to the Trash.
struct PhoneAICommandBar: View {
    @Bindable var pane: PaneModel
    let phone: PhoneBrowser
    @Binding var selection: Set<DeviceMediaItem.ID>
    /// The other pane's folder; copies go here.
    let destination: PanelModel
    @State private var command = ""
    @State private var assistant = PhoneAICommandModel()
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        AICommandField(
            command: $command,
            phase: assistant.phase,
            scope: scopeDescription,
            placeholder: "e.g. “Copy last week’s videos”",
            onRun: run,
            onStop: assistant.cancel,
            onClose: { pane.isAICommandVisible = false }
        )
        .onChange(of: assistant.highlighted) { _, ids in
            if let ids { selection = ids }
        }
        .sheet(item: $assistant.review) { review in
            PhoneCopyReviewView(review: review, phone: phone, destinationName: destinationName) { ids in
                apply(ids)
            }
        }
    }

    private var destinationName: String {
        destination.directory?.lastPathComponent ?? String(localized: "the other pane")
    }

    private var scopeDescription: String {
        let source = selection.isEmpty
            ? String(localized: "\(phone.items.count) items on the phone")
            : String(localized: "\(selection.count) selected items")
        return String(localized: "Scope: \(source) · copies go to “\(destinationName)”")
    }

    private func run() {
        guard destination.directory != nil else {
            assistant.phase = .message(String(localized: "Open a folder in the other pane first; copies go there."), isError: true)
            return
        }
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        assistant.run(command, phone: phone, selection: selection, destinationName: destinationName)
    }

    private func apply(_ ids: [DeviceMediaItem.ID]) {
        guard let directory = destination.directory else { return }
        let destination = destination
        assistant.phase = .working(String(localized: "Copying 0/\(ids.count)…"))
        Task {
            var copied: [URL] = []
            do {
                copied = try await phone.copy(ids, to: directory) { done, total in
                    assistant.phase = .working(String(localized: "Copying \(done)/\(total)…"))
                }
                assistant.phase = .message(String(localized: "Copied \(copied.count) items. Press ⌘Z to undo."), isError: false)
                command = ""
            } catch {
                assistant.phase = .message(error.localizedDescription, isError: true)
            }
            destination.reload()
            guard !copied.isEmpty else { return }
            let files = copied
            undoManager?.registerUndo(withTarget: destination) { destination in
                Task { @MainActor in
                    let trash = PlanExecutor.systemTrash
                    await Task.detached { for url in files { _ = try? trash(url) } }.value
                    destination.reload()
                }
            }
            undoManager?.setActionName(String(localized: "Copy from Phone"))
        }
    }
}
