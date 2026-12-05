import FileCore
import Foundation
import Observation
import RemoteCore

/// Runs "Route to…" transfers one after another and reports progress for the status bar.
@MainActor
@Observable
final class TransferCenter {
    struct Progress: Equatable {
        let title: String
        var done: Int
        var total: Int
    }

    private(set) var progress: Progress?
    /// The last transfer's errors, shown as an alert.
    var failure: String?
    /// Bumped after every transfer, so folder screens reload.
    private(set) var generation = 0

    @ObservationIgnored private let sessions: RemoteSessions
    @ObservationIgnored private var task: Task<Void, Never>?

    init(sessions: RemoteSessions) {
        self.sessions = sessions
    }

    var isRunning: Bool { progress != nil }

    func route(_ items: [RouteItem], from source: BrowseRoute, to destination: BrowseRoute, mode: RouteTransfer.Mode) {
        guard !items.isEmpty, task == nil else { return }
        let title = mode == .move ? String(localized: "Moving") : String(localized: "Copying")
        progress = Progress(title: title, done: 0, total: items.count)
        task = Task {
            defer {
                progress = nil
                task = nil
                generation += 1
            }
            do {
                let from = try await sessions.location(for: source)
                let to = try await sessions.location(for: destination)
                let result = await RouteTransfer(operations: FileOperations(trash: AppTrash.standard.trash)).run(items, to: to, from: from, mode: mode) { done, total in
                    Task { @MainActor in self.progress?.done = done; self.progress?.total = total }
                }
                if !result.failures.isEmpty { failure = result.failures.joined(separator: "\n") }
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    func cancel() {
        task?.cancel()
    }
}
