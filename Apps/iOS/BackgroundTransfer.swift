import BackgroundTasks
import LinkCore
import UIKit

/// Keeps the Mac link alive while the app is in the background, within what iOS allows:
/// - a copy the Mac announced runs as a continued-processing task (progress on the Lock Screen),
///   so it finishes with the screen locked;
/// - otherwise a short grace period lets an in-flight request finish before the server stops.
@MainActor
final class BackgroundTransfer {
    static let identifierPrefix = "com.redsoft.routefm.sendToMac"

    /// Called when background work ends (finished, expired or grace over); the app stops serving if it is still in the background.
    var onBackgroundWorkEnded: () -> Void = {}

    private var task: BGContinuedProcessingTask?
    private var latest: LinkServer.Transfer?
    private var isRegistered = false
    private var graceTask: UIBackgroundTaskIdentifier = .invalid

    var isActive: Bool { task != nil || latest != nil }

    func update(_ transfer: LinkServer.Transfer?) {
        let started = latest == nil && transfer != nil
        latest = transfer
        guard let transfer else {
            finish(success: true)
            return
        }
        if started, task == nil { submit(transfer) }
        report(transfer)
    }

    /// The app moved to the background with no transfer running: keep serving briefly.
    func beginGracePeriod() {
        guard graceTask == .invalid else { return }
        graceTask = UIApplication.shared.beginBackgroundTask(withName: "Mac link") { [weak self] in
            self?.endGracePeriod()
            self?.onBackgroundWorkEnded()
        }
    }

    func endGracePeriod() {
        guard graceTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(graceTask)
        graceTask = .invalid
    }

    private func submit(_ transfer: LinkServer.Transfer) {
        registerIfNeeded()
        let request = BGContinuedProcessingTaskRequest(
            identifier: "\(Self.identifierPrefix).\(UUID().uuidString)",
            title: Self.title(transfer),
            subtitle: String(localized: "\(transfer.total) items")
        )
        request.strategy = .fail
        // Fails when the app is not in the foreground; the grace period still covers short copies.
        try? BGTaskScheduler.shared.submit(request)
    }

    private func registerIfNeeded() {
        guard !isRegistered else { return }
        isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: "\(Self.identifierPrefix).*", using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else { return }
                self?.started(task)
            }
        }
    }

    private func started(_ task: BGContinuedProcessingTask) {
        guard let latest else {
            // The copy already finished before the system started the task.
            task.setTaskCompleted(success: true)
            return
        }
        self.task = task
        task.expirationHandler = { [weak self] in
            MainActor.assumeIsolated {
                self?.task = nil
                self?.onBackgroundWorkEnded()
            }
        }
        report(latest)
    }

    private func report(_ transfer: LinkServer.Transfer) {
        guard let task else { return }
        task.progress.totalUnitCount = Int64(transfer.total)
        task.progress.completedUnitCount = Int64(transfer.sent)
        task.updateTitle(Self.title(transfer), subtitle: String(localized: "\(transfer.sent) of \(transfer.total)"))
    }

    private static func title(_ transfer: LinkServer.Transfer) -> String {
        transfer.isReceiving ? String(localized: "Receiving from Mac") : String(localized: "Sending to Mac")
    }

    private func finish(success: Bool) {
        latest = nil
        guard let task else { return }
        task.setTaskCompleted(success: success)
        self.task = nil
        onBackgroundWorkEnded()
    }
}
