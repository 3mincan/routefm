import AICore
import DeviceCore
import Foundation
import Observation

/// Runs an AI request against the phone's library; the only possible result is a list of items to copy.
@MainActor
@Observable
final class PhoneAICommandModel {
    struct Review: Identifiable {
        let id = UUID()
        let summary: String
        let items: [(item: DeviceMediaItem, reason: String)]
        let rejected: [String]
    }

    var phase: AICommandPhase = .idle
    var review: Review?
    /// Items the AI wants to show ("find … and show me"); the pane selects them.
    var highlighted: Set<DeviceMediaItem.ID>?
    @ObservationIgnored private var task: Task<Void, Never>?

    func run(_ command: String, phone: PhoneBrowser, selection: Set<DeviceMediaItem.ID>, destinationName: String) {
        task?.cancel()
        highlighted = nil
        phase = .working(String(localized: "Planning…"))
        let library = phone.items
        task = Task {
            do {
                let assistant = CatalogAssistant(model: try AISettings.current().makeModel())
                let catalog = library.map { item in
                    CatalogAssistant.Item(
                        id: item.id, name: item.name, contentType: item.contentType, size: item.size > 0 ? item.size : nil,
                        date: item.creationDate, duration: item.duration, pixelCount: item.pixelWidth * item.pixelHeight
                    )
                }
                let outcome = try await assistant.run(
                    command, items: catalog, selection: selection, destinationName: destinationName,
                    thumbnail: { id in await phone.thumbnail(for: id) },
                    progress: { progress in Task { @MainActor in self.show(progress) } }
                )
                guard !Task.isCancelled else { return }
                switch outcome {
                case .refused(let message):
                    phase = .message(message, isError: true)
                case .plan(let summary, let copies, let selected, let rejected):
                    if !selected.isEmpty { highlighted = Set(selected) }
                    if copies.isEmpty {
                        phase = .message(summary, isError: selected.isEmpty && !rejected.isEmpty)
                    } else {
                        let byID = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
                        phase = .idle
                        review = Review(summary: summary, items: copies.compactMap { entry in byID[entry.id].map { ($0, entry.reason) } }, rejected: rejected)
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

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    private func show(_ progress: FileAssistant.Progress) {
        guard phase.isWorking else { return }
        switch progress {
        case .analyzingImages(let done, let total): phase = .working(String(localized: "Comparing photos \(done)/\(total)…"))
        case .scanning, .planning: phase = .working(String(localized: "Planning…"))
        }
    }
}
