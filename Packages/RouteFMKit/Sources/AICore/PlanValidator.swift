import Foundation

/// Turns a model's proposal into an `OperationPlan`, dropping anything outside the scope folder,
/// anything the user did not allow, and anything that cannot be applied. This — not the prompt —
/// is what limits the AI to organizing files in one folder.
public struct PlanValidator: Sendable {
    public let scope: URL
    public let permissions: AIPermissions

    public init(scope: URL, permissions: AIPermissions) {
        self.scope = scope.standardizedFileURL.resolvingSymlinksInPath()
        self.permissions = permissions
    }

    public func validate(_ response: PlanResponse) -> OperationPlan {
        var steps: [PlanStep] = []
        var highlighted: [URL] = []
        var rejected: [String] = []
        var createdFolders: Set<String> = []
        var touched: Set<String> = []
        let fileManager = FileManager.default

        for proposal in expandingPatterns(response.operations, rejected: &rejected) {
            if proposal.action == .select {
                // Read-only: only needs to point at an existing item inside the folder.
                if let url = try? resolve(proposal.path), fileManager.fileExists(atPath: url.path) {
                    if !highlighted.contains(url) { highlighted.append(url) }
                } else {
                    rejected.append("select “\(proposal.path)”: not found")
                }
                continue
            }
            if proposal.action == .createFolder, let url = try? resolve(proposal.path), createdFolders.contains(url.path) {
                continue // already added for a move into it
            }
            do {
                // "Move to Documents" without creating Documents first: the folder is added to the plan.
                if proposal.action == .move, permissions.createFolders,
                   let folder = try? resolve(proposal.operation.destination), !fileManager.fileExists(atPath: folder.path) {
                    for missing in missingFolders(upTo: folder, createdFolders: createdFolders, fileManager: fileManager) {
                        createdFolders.insert(missing.path)
                        touched.insert(missing.path)
                        steps.append(PlanStep(id: steps.count, operation: .createDirectory(missing), reason: ""))
                    }
                }
                let operation = try check(proposal.operation, createdFolders: createdFolders, touched: touched, fileManager: fileManager)
                if case .createDirectory(let url) = operation { createdFolders.insert(url.path) }
                touched.insert(operation.subject.path)
                steps.append(PlanStep(id: steps.count, operation: operation, reason: proposal.operation.reason))
            } catch let error as Rejection {
                // A pattern naturally also matches items it can't act on (the destination itself, items
                // already there or already in the plan); those are skipped quietly.
                if proposal.fromPattern, error.isExpectedForPattern { continue }
                rejected.append("\(proposal.action.rawValue) “\(proposal.path)”: \(error.message)")
            } catch {
                rejected.append("\(proposal.action.rawValue) “\(proposal.path)”: \(error.localizedDescription)")
            }
        }
        // A pattern that matched nothing is only news when nothing else did: alternatives such as
        // "Screenshot*" and "Ekran Resmi*" are normal, and only one of them fits a given Mac's language.
        let unmatched = response.operations.map(\.path).filter { path in
            Self.isPattern(path) && rejected.contains { $0.hasSuffix("“\(path)”\(Self.noMatch)") }
        }
        if !steps.isEmpty || !highlighted.isEmpty {
            rejected.removeAll { $0.hasSuffix(Self.noMatch) }
        }
        return OperationPlan(summary: response.message, steps: steps, highlighted: highlighted, rejected: rejected,
                             unmatchedPatterns: Array(NSOrderedSet(array: unmatched)) as? [String] ?? unmatched)
    }

    static let noMatch = ": no items match"

    struct Rejection: Error {
        let message: String
        var isExpectedForPattern = false
    }

    // MARK: Patterns

    /// An operation whose path is a pattern ("*.dmg", "Screenshot*.png") stands for every matching item in
    /// the folder, including items the model was not shown, so a whole kind can be handled in one line.
    struct Proposal {
        let operation: PlanResponse.Operation
        let fromPattern: Bool
        var action: PlanResponse.Action { operation.action }
        var path: String { operation.path }
    }

    static func isPattern(_ path: String) -> Bool {
        path.contains("*") || path.contains("?")
    }

    private func expandingPatterns(_ operations: [PlanResponse.Operation], rejected: inout [String]) -> [Proposal] {
        var candidates: [String]?
        var result: [Proposal] = []
        for operation in operations {
            guard Self.isPattern(operation.path) else {
                result.append(Proposal(operation: operation, fromPattern: false))
                continue
            }
            guard [.move, .trash, .select].contains(operation.action) else {
                rejected.append("\(operation.action.rawValue) “\(operation.path)”: patterns only work with move, trash and select")
                continue
            }
            let all = candidates ?? itemPaths()
            candidates = all
            let matches = all.filter { Self.matches(operation.path, $0) }
            if matches.isEmpty {
                rejected.append("\(operation.action.rawValue) “\(operation.path)”\(Self.noMatch)")
            }
            for path in matches {
                let concrete = PlanResponse.Operation(
                    action: operation.action, path: path, destination: operation.destination,
                    newName: "", reason: operation.reason
                )
                result.append(Proposal(operation: concrete, fromPattern: true))
            }
        }
        return result
    }

    /// Visible items in the folder (and below it when the user allowed subfolders), as relative paths.
    private func itemPaths() -> [String] {
        let options: FileManager.DirectoryEnumerationOptions = permissions.includeSubfolders
            ? [.skipsHiddenFiles, .skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]
        guard let enumerator = FileManager.default.enumerator(at: scope, includingPropertiesForKeys: nil, options: options) else { return [] }
        var paths: [String] = []
        while let url = enumerator.nextObject() as? URL, paths.count < 20_000 {
            if let path = FolderInventory.relativePath(of: url, in: scope) { paths.append(path) }
        }
        return paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Case-insensitive shell-style match; a pattern without "/" matches the item's name at any depth.
    static func matches(_ pattern: String, _ path: String) -> Bool {
        let subject = pattern.contains("/") ? path : (path as NSString).lastPathComponent
        return fnmatch(pattern, subject, FNM_CASEFOLD) == 0
    }

    private func check(
        _ proposal: PlanResponse.Operation,
        createdFolders: Set<String>,
        touched: Set<String>,
        fileManager: FileManager
    ) throws -> PlannedOperation {
        let subject = try resolve(proposal.path)
        guard !touched.contains(subject.path) else { throw Rejection(message: "already part of the plan", isExpectedForPattern: true) }
        let exists = fileManager.fileExists(atPath: subject.path)

        switch proposal.action {
        case .createFolder:
            guard permissions.createFolders else { throw Rejection(message: "creating folders is turned off in Settings") }
            guard !exists, !createdFolders.contains(subject.path) else { throw Rejection(message: "already exists") }
            try requireFolder(subject.deletingLastPathComponent(), createdFolders: createdFolders, fileManager: fileManager)
            return .createDirectory(subject)

        case .move:
            guard permissions.moveAndRename else { throw Rejection(message: "moving is turned off in Settings") }
            guard exists else { throw Rejection(message: "not found") }
            let folder = try resolve(proposal.destination, allowScopeItself: true)
            try requireFolder(folder, createdFolders: createdFolders, fileManager: fileManager)
            guard folder.path != subject.deletingLastPathComponent().path else {
                throw Rejection(message: "already in that folder", isExpectedForPattern: true)
            }
            guard !(folder.path + "/").hasPrefix(subject.path + "/") else {
                throw Rejection(message: "cannot move a folder into itself", isExpectedForPattern: true)
            }
            guard !fileManager.fileExists(atPath: folder.appending(path: subject.lastPathComponent).path) else {
                throw Rejection(message: "an item with the same name is already in the destination")
            }
            return .move(from: subject, toFolder: folder)

        case .rename:
            guard permissions.moveAndRename else { throw Rejection(message: "renaming is turned off in Settings") }
            guard exists else { throw Rejection(message: "not found") }
            let name = proposal.newName.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains(":") else {
                throw Rejection(message: "“\(proposal.newName)” is not a valid name")
            }
            guard name != subject.lastPathComponent else { throw Rejection(message: "name is unchanged") }
            guard !fileManager.fileExists(atPath: subject.deletingLastPathComponent().appending(path: name).path) else {
                throw Rejection(message: "“\(name)” already exists")
            }
            return .rename(subject, newName: name)

        case .trash:
            guard permissions.moveToTrash else { throw Rejection(message: "moving to Trash is turned off in Settings") }
            guard exists else { throw Rejection(message: "not found") }
            return .moveToTrash(subject)

        case .copy:
            throw Rejection(message: "copying is only available for phone items")
        case .select:
            throw Rejection(message: "unexpected")
        }
    }

    /// Resolves a model-supplied relative path, refusing anything that lands outside `scope`
    /// (absolute paths, `..`, symlinks pointing elsewhere) and, by default, the scope folder itself.
    func resolve(_ relativePath: String, allowScopeItself: Bool = false) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { throw Rejection(message: "outside the folder") }
        let candidate = trimmed.isEmpty || trimmed == "." ? scope : scope.appending(path: trimmed).standardizedFileURL
        // Resolve symlinks of the existing part so a link can't point the plan elsewhere.
        let resolved = Self.resolvingExistingSymlinks(candidate)
        if resolved.path == scope.path {
            guard allowScopeItself else { throw Rejection(message: "cannot change the folder itself") }
            return scope
        }
        // A pattern can match a link that leads elsewhere; that match is dropped quietly, a named path is reported.
        guard resolved.path.hasPrefix(scope.path + "/") else { throw Rejection(message: "outside the folder", isExpectedForPattern: true) }
        return resolved
    }

    /// `folder` and any missing parents inside the scope, outermost first, that neither exist nor are planned.
    private func missingFolders(upTo folder: URL, createdFolders: Set<String>, fileManager: FileManager) -> [URL] {
        var missing: [URL] = []
        var current = folder
        while current.path.hasPrefix(scope.path + "/"), !fileManager.fileExists(atPath: current.path), !createdFolders.contains(current.path) {
            missing.insert(current, at: 0)
            current.deleteLastPathComponent()
        }
        return missing
    }

    private func requireFolder(_ folder: URL, createdFolders: Set<String>, fileManager: FileManager) throws {
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue
        guard exists || createdFolders.contains(folder.path) else { throw Rejection(message: "destination folder does not exist") }
    }

    private static func resolvingExistingSymlinks(_ url: URL) -> URL {
        var existing = url
        var missing: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in missing { resolved.append(path: component) }
        return resolved.standardizedFileURL
    }
}
