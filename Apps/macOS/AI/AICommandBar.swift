import AICore
import SwiftUI

/// AI bar for a pane showing a folder (Files, or the Terminal's folder): plan → review → apply, ⌘Z undoes it.
/// The AI only ever sees and changes this folder.
struct AICommandBar: View {
    @Bindable var pane: PaneModel
    /// Files panes pass the list selection; the Terminal works on the whole folder.
    var usesSelection = true
    @State private var command = ""
    @State private var assistant = AICommandModel()
    @Environment(\.undoManager) private var undoManager

    private var panel: PanelModel { pane.files }

    var body: some View {
        AICommandField(
            command: $command,
            phase: assistant.phase,
            scope: scopeDescription,
            placeholder: "e.g. “Move duplicate photos to the Trash”",
            onRun: run,
            onStop: assistant.cancel,
            onClose: { pane.isAICommandVisible = false }
        )
        .onChange(of: assistant.highlightedTitle) { _, title in
            // "List the similar photos": open a results list in this pane instead of only selecting
            // whatever happens to be in the folder.
            guard let title, let urls = assistant.highlighted, !urls.isEmpty else { return }
            panel.showResults(urls, title: title)
        }
        .onChange(of: assistant.highlighted) { _, urls in
            guard let urls else { return }
            // Match by resolved path: the AI's paths are resolved, the list's may not be (e.g. /var vs /private/var).
            let wanted = Set(urls.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
            panel.selection = Set(panel.items.map(\.url).filter { wanted.contains($0.standardizedFileURL.resolvingSymlinksInPath().path) })
        }
        .sheet(item: $assistant.review) { review in
            PlanReviewView(plan: review.plan, directory: review.directory) { steps in
                apply(steps)
            }
        }
    }

    private var selectedURLs: [URL] {
        usesSelection ? panel.items.map(\.url).filter(panel.selection.contains) : []
    }

    private var scopeDescription: String {
        let folder = panel.directory?.lastPathComponent ?? ""
        // The selection is a hint ("rename these"), not a limit: the AI always sees the whole folder.
        return selectedURLs.isEmpty
            ? String(localized: "Scope: “\(folder)” · \(panel.items.count) items")
            : String(localized: "Scope: “\(folder)” · \(panel.items.count) items, \(selectedURLs.count) selected")
    }

    private func run() {
        guard let directory = panel.directory, !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        assistant.run(command, in: directory, selection: selectedURLs)
    }

    private func apply(_ steps: [PlanStep]) {
        assistant.apply(steps, in: panel, undoManager: undoManager) { command = "" }
    }
}
