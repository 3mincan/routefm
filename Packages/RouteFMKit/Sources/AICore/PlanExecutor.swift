import Foundation

/// Applies confirmed plan steps in order and records how to reverse each one.
/// Deletions only ever go to the Trash.
public struct PlanExecutor: Sendable {
    public typealias Trash = @Sendable (URL) throws -> URL

    private let trash: Trash

    /// `trash` returns where the item ended up; tests inject a temporary folder instead of the real Trash.
    public init(trash: @escaping Trash = PlanExecutor.systemTrash) {
        self.trash = trash
    }

    public static let systemTrash: Trash = { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }

    public struct Result: Sendable {
        /// Inverse moves, newest first; pass to `undo(_:)`.
        public let undoSteps: [UndoStep]
        public let failures: [String]
        public var appliedCount: Int { undoSteps.count }
    }

    public enum UndoStep: Sendable, Hashable {
        case move(from: URL, to: URL)
        case removeEmptyFolder(URL)
    }

    /// Applies steps one by one; a failing step is reported and skipped, the rest continue.
    public func apply(_ steps: [PlanStep]) async -> Result {
        let trash = trash
        return await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            var undo: [UndoStep] = []
            var failures: [String] = []
            for step in steps {
                do {
                    switch step.operation {
                    case .createDirectory(let url):
                        try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
                        undo.insert(.removeEmptyFolder(url), at: 0)
                    case .move(let from, let folder):
                        let destination = folder.appending(path: from.lastPathComponent)
                        try fileManager.moveItem(at: from, to: destination)
                        undo.insert(.move(from: destination, to: from), at: 0)
                    case .rename(let url, let newName):
                        let destination = url.deletingLastPathComponent().appending(path: newName)
                        try fileManager.moveItem(at: url, to: destination)
                        undo.insert(.move(from: destination, to: url), at: 0)
                    case .moveToTrash(let url):
                        let trashed = try trash(url)
                        undo.insert(.move(from: trashed, to: url), at: 0)
                    }
                } catch {
                    failures.append("\(step.operation.subject.lastPathComponent): \(error.localizedDescription)")
                }
            }
            return Result(undoSteps: undo, failures: failures)
        }.value
    }

    /// Reverses an applied plan (restores trashed items, moves things back, removes created folders).
    public func undo(_ steps: [UndoStep]) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            var failures: [String] = []
            for step in steps {
                do {
                    switch step {
                    case .move(let from, let to):
                        try fileManager.moveItem(at: from, to: to)
                    case .removeEmptyFolder(let url):
                        if try fileManager.contentsOfDirectory(atPath: url.path).isEmpty {
                            try fileManager.removeItem(at: url)
                        }
                    }
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
            return failures
        }.value
    }
}
