import AICore
import Foundation
import Observation
import RemoteCore

/// Runs an AI request against the server folder a Remote pane shows.
@MainActor
@Observable
final class RemoteAICommandModel {
    struct Review: Identifiable {
        let id = UUID()
        let plan: RemoteAssistant.Plan
        /// Everything that was listed, to rebuild `RemoteItem`s when applying.
        let items: [String: RemoteItem]
    }

    var phase: AICommandPhase = .idle
    var review: Review?
    var highlighted: Set<String>?
    @ObservationIgnored private var task: Task<Void, Never>?

    func run(_ command: String, remote: RemotePanelModel) {
        task?.cancel()
        highlighted = nil
        phase = .working(String(localized: "Reading the folder…"))
        let settings = AISettings.current()
        let source = remote.source
        let folder = remote.path
        let selection = Set(remote.selectedRemoteItems.map(\.path))
        task = Task {
            do {
                let listing = try await Self.inventory(source: source, folder: folder, recursive: settings.permissions.includeSubfolders)
                let assistant = RemoteAssistant(model: try settings.makeModel(), permissions: settings.permissions)
                let outcome = try await assistant.run(
                    command,
                    folder: folder,
                    items: listing.map { RemoteAssistant.Item(path: $0.path, name: $0.name, isDirectory: $0.isDirectory, size: $0.size, modified: $0.modified) },
                    selection: selection,
                    imageData: { path in await Self.imageData(source: source, path: path) },
                    progress: { progress in Task { @MainActor in self.show(progress) } }
                )
                guard !Task.isCancelled else { return }
                switch outcome {
                case .refused(let message):
                    phase = .message(message, isError: true)
                case .plan(let plan):
                    if !plan.selected.isEmpty { highlighted = Set(plan.selected) }
                    if plan.steps.isEmpty {
                        phase = .message(plan.summary, isError: plan.selected.isEmpty && !plan.rejected.isEmpty)
                    } else {
                        phase = .idle
                        review = Review(plan: plan, items: Dictionary(listing.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }))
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

    /// Applies the reviewed steps; moves, renames and new folders can be undone, deletions can't.
    func apply(_ steps: [RemoteAssistant.Step], items: [String: RemoteItem], on remote: RemotePanelModel,
               undoManager: UndoManager?, onSuccess: @escaping @MainActor () -> Void = {}) {
        let source = remote.source
        phase = .working(String(localized: "Applying…"))
        Task {
            var undo: [(item: RemoteItem, back: String)] = []
            var created: [String] = []
            var failures: [String] = []
            for step in steps {
                do {
                    switch step.operation {
                    case .createFolder(let path):
                        try await source.createDirectory(path)
                        created.append(path)
                    case .move(let path, let folder):
                        guard let item = items[path] else { continue }
                        let target = RemotePath.join(folder, item.name) + (item.path.hasSuffix("/") ? "/" : "")
                        try await source.rename(item, to: target)
                        undo.insert((RemoteItem(name: item.name, path: target, isDirectory: item.isDirectory), item.path), at: 0)
                    case .rename(let path, let newName):
                        guard let item = items[path] else { continue }
                        let target = RemotePanelModel.renamedPath(item, to: newName)
                        try await source.rename(item, to: target)
                        undo.insert((RemoteItem(name: newName, path: target, isDirectory: item.isDirectory), item.path), at: 0)
                    case .delete(let path):
                        guard let item = items[path] else { continue }
                        try await source.delete(item)
                    }
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
            remote.reload()
            if !undo.isEmpty || !created.isEmpty {
                undoManager?.registerUndo(withTarget: remote) { remote in
                    Task { @MainActor in
                        for entry in undo { try? await source.rename(entry.item, to: entry.back) }
                        for folder in created.reversed() {
                            try? await source.delete(RemoteItem(name: RemotePath.name(of: folder), path: folder, isDirectory: true))
                        }
                        remote.reload()
                    }
                }
                undoManager?.setActionName(String(localized: "AI Changes"))
            }
            phase = failures.isEmpty
                ? .message(String(localized: "Applied \(steps.count) changes."), isError: false)
                : .message(String(localized: "\(failures.count) failed: \(failures.joined(separator: "; "))"), isError: true)
            if failures.isEmpty { onSuccess() }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    /// The folder's items, plus subfolders' (breadth first, up to 500) when Settings allow it.
    private static func inventory(source: any RemoteFileSource, folder: String, recursive: Bool) async throws -> [RemoteItem] {
        var items = try await source.list(folder)
        guard recursive else { return items }
        var queue = items.filter(\.isDirectory).map(\.path)
        while let next = queue.first, items.count < 500 {
            queue.removeFirst()
            try Task.checkCancellation()
            let children = try await source.list(next)
            items += children
            queue += children.filter(\.isDirectory).map(\.path)
        }
        return Array(items.prefix(500))
    }

    /// Downloads an image for similar-photo analysis (skipping very large files).
    private static func imageData(source: any RemoteFileSource, path: String) async -> Data? {
        let local = URL.temporaryDirectory.appending(path: "RemoteAI-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: local) }
        guard (try? await source.download(path, to: local)) != nil,
              let size = try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 40_000_000 else { return nil }
        return try? Data(contentsOf: local)
    }

    private func show(_ progress: FileAssistant.Progress) {
        guard phase.isWorking else { return }
        switch progress {
        case .analyzingImages(let done, let total): phase = .working(String(localized: "Comparing photos \(done)/\(total)…"))
        case .scanning, .planning: phase = .working(String(localized: "Planning…"))
        }
    }
}
