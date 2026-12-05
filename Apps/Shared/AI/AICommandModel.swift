import AICore
import FileCore
import Foundation
import Observation

/// Runs one AI command for a pane and holds the resulting plan until the user reviews it.
@MainActor
@Observable
final class AICommandModel {
    struct Review: Identifiable {
        let id = UUID()
        let plan: OperationPlan
        let directory: URL
    }

    var phase: AICommandPhase = .idle
    var review: Review?
    /// Items the AI wants to show; the pane lists them.
    var highlighted: [URL]?
    /// Summary to head the list of `highlighted` items.
    var highlightedTitle: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func run(_ command: String, in directory: URL, selection: [URL]) {
        task?.cancel()
        highlighted = nil
        highlightedTitle = nil
        phase = .working(String(localized: "Reading the folder…"))
        task = Task {
            do {
                let settings = AISettings.current()
                let assistant = FileAssistant(model: try settings.makeModel(), permissions: settings.permissions)
                let outcome = try await assistant.run(command, in: directory, selection: selection) { progress in
                    Task { @MainActor in self.show(progress) }
                }
                guard !Task.isCancelled else { return }
                switch outcome {
                case .refused(let message):
                    phase = .message(message, isError: true)
                case .plan(let plan):
                    if !plan.highlighted.isEmpty {
                        highlighted = plan.highlighted
                        highlightedTitle = plan.summary
                    }
                    if plan.steps.isEmpty, plan.highlighted.isEmpty, !plan.unmatchedPatterns.isEmpty {
                        // The request was understood, but there are no such files here (e.g. screenshots
                        // are saved to the Desktop, not Downloads): say so instead of showing an empty plan.
                        let patterns = plan.unmatchedPatterns.map { "“\($0)”" }.joined(separator: ", ")
                        phase = .message(String(localized: "No files in this folder match \(patterns)."), isError: false)
                    } else if plan.steps.isEmpty {
                        // Nothing to change ("show me …"): just report; the pane selects the items.
                        phase = .message(plan.summary, isError: plan.highlighted.isEmpty && !plan.rejected.isEmpty)
                    } else {
                        phase = .idle
                        review = Review(plan: plan, directory: directory)
                    }
                }
            } catch is CancellationError {
                phase = .idle
            } catch {
                guard !Task.isCancelled else { return }
                phase = .message(error.localizedDescription, isError: true)
            }
        }
    }

    /// Applies the reviewed steps, refreshes `panel`, and registers one undo for all of them.
    func apply(_ steps: [PlanStep], in panel: PanelModel, undoManager: UndoManager?, onSuccess: @escaping @MainActor () -> Void = {}) {
        #if os(iOS)
        let executor = PlanExecutor(trash: AppTrash.standard.trash)
        #else
        let executor = PlanExecutor()
        #endif
        phase = .working(String(localized: "Applying…"))
        Task {
            let result = await executor.apply(steps)
            panel.reload()
            if result.appliedCount > 0 {
                undoManager?.registerUndo(withTarget: panel) { panel in
                    Task { @MainActor in
                        _ = await executor.undo(result.undoSteps)
                        panel.reload()
                    }
                }
                undoManager?.setActionName(String(localized: "AI Changes"))
            }
            if result.failures.isEmpty {
                #if os(macOS)
                phase = .message(String(localized: "Applied \(result.appliedCount) changes. Press ⌘Z to undo."), isError: false)
                #else
                phase = .message(String(localized: "Applied \(result.appliedCount) changes."), isError: false)
                #endif
                onSuccess()
            } else {
                phase = .message(
                    String(localized: "Applied \(result.appliedCount); \(result.failures.count) failed: \(result.failures.joined(separator: "; "))"),
                    isError: true
                )
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    private func show(_ progress: FileAssistant.Progress) {
        guard phase.isWorking else { return }
        switch progress {
        case .scanning: phase = .working(String(localized: "Reading the folder…"))
        case .planning: phase = .working(String(localized: "Planning…"))
        case .analyzingImages(let done, let total): phase = .working(String(localized: "Comparing photos \(done)/\(total)…"))
        }
    }
}
