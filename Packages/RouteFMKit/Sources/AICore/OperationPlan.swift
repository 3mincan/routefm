import Foundation

/// A file operation the user can preview and confirm. The AI never touches the file system;
/// it can only propose these, and `PlanValidator` checks each one before it is shown.
public enum PlannedOperation: Hashable, Sendable {
    case createDirectory(URL)
    /// Moves `from` into the folder `to` keeping its name; `to` is the folder, not the final path.
    case move(from: URL, toFolder: URL)
    case rename(URL, newName: String)
    case moveToTrash(URL)

    /// The item the operation acts on.
    public var subject: URL {
        switch self {
        case .createDirectory(let url), .rename(let url, _), .moveToTrash(let url): url
        case .move(let from, _): from
        }
    }
}

public struct PlanStep: Identifiable, Hashable, Sendable {
    public let id: Int
    public let operation: PlannedOperation
    public let reason: String

    public init(id: Int, operation: PlannedOperation, reason: String) {
        self.id = id
        self.operation = operation
        self.reason = reason
    }
}

public struct OperationPlan: Hashable, Sendable {
    public let summary: String
    public let steps: [PlanStep]
    /// Items to highlight in the pane ("show me …"); never changes anything.
    public let highlighted: [URL]
    /// Proposed operations that failed validation, with the reason (shown to the user, never applied).
    public let rejected: [String]
    /// Patterns ("Screenshot*") that matched no item: when nothing else is planned, the user is told
    /// that no such files are here rather than shown an empty plan.
    public let unmatchedPatterns: [String]

    public init(summary: String, steps: [PlanStep], highlighted: [URL] = [], rejected: [String] = [], unmatchedPatterns: [String] = []) {
        self.summary = summary
        self.steps = steps
        self.highlighted = highlighted
        self.rejected = rejected
        self.unmatchedPatterns = unmatchedPatterns
    }
}

/// What the user allowed in Settings › AI.
public struct AIPermissions: Hashable, Sendable, Codable {
    public var createFolders: Bool
    public var moveAndRename: Bool
    public var moveToTrash: Bool
    public var includeSubfolders: Bool

    public init(createFolders: Bool = true, moveAndRename: Bool = true, moveToTrash: Bool = true, includeSubfolders: Bool = false) {
        self.createFolders = createFolders
        self.moveAndRename = moveAndRename
        self.moveToTrash = moveToTrash
        self.includeSubfolders = includeSubfolders
    }
}
