import Foundation

/// Finder-style file operations (Trash, duplicate, copy/move, new folder, rename), each returning
/// the steps that undo it. Nothing is ever deleted permanently: undoing a copy moves it to the Trash.
public struct FileOperations: Sendable {
    public typealias Trash = @Sendable (URL) throws -> URL

    public enum UndoStep: Sendable, Hashable {
        case move(from: URL, to: URL)
        /// Undo of something created (copy, duplicate, new folder): move it to the Trash.
        case trash(URL)
        /// Undo of a tag change: put back the tags the item had.
        case setTags(URL, [String])
    }

    public struct Result: Sendable {
        /// New or moved items, in their final location.
        public var items: [URL] = []
        /// Steps that reverse the operation, in the order to run them.
        public var undo: [UndoStep] = []
        public var failures: [String] = []
    }

    private let trashItem: Trash

    /// `trash` returns where the item ended up; tests pass a temporary folder instead of the real Trash.
    public init(trash: @escaping Trash = FileOperations.systemTrash) {
        trashItem = trash
    }

    public static let systemTrash: Trash = { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }

    public func moveToTrash(_ urls: [URL]) async -> Result {
        await run(urls) { url, result in
            let trashed = try trashItem(url)
            result.items.append(trashed)
            result.undo.insert(.move(from: trashed, to: url), at: 0)
        }
    }

    /// Finder's Duplicate: "name copy.ext", "name copy 2.ext", … next to the original.
    public func duplicate(_ urls: [URL]) async -> Result {
        await run(urls) { url, result in
            let copy = Self.availableURL(for: url.lastPathComponent, in: url.deletingLastPathComponent(), style: .copy)
            try FileManager.default.copyItem(at: url, to: copy)
            result.items.append(copy)
            result.undo.insert(.trash(copy), at: 0)
        }
    }

    /// Paste: copies into `folder`; a name clash keeps both ("name 2.ext"), or "name copy.ext" in the same folder.
    public func copy(_ urls: [URL], into folder: URL) async -> Result {
        await run(urls) { url, result in
            let sameFolder = Self.samePath(url.deletingLastPathComponent(), folder)
            let destination = Self.availableURL(for: url.lastPathComponent, in: folder, style: sameFolder ? .copy : .number)
            try FileManager.default.copyItem(at: url, to: destination)
            result.items.append(destination)
            result.undo.insert(.trash(destination), at: 0)
        }
    }

    /// Move Item Here (⌥⌘V); items already in `folder` are left alone.
    public func move(_ urls: [URL], into folder: URL) async -> Result {
        await run(urls.filter { !Self.samePath($0.deletingLastPathComponent(), folder) }) { url, result in
            if (folder.standardizedFileURL.path + "/").hasPrefix(url.standardizedFileURL.path + "/") {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            let destination = Self.availableURL(for: url.lastPathComponent, in: folder, style: .number)
            try FileManager.default.moveItem(at: url, to: destination)
            result.items.append(destination)
            result.undo.insert(.move(from: destination, to: url), at: 0)
        }
    }

    /// "untitled folder", "untitled folder 2", …
    public func newFolder(in folder: URL, name: String = String(localized: "untitled folder")) async -> Result {
        await run([folder]) { folder, result in
            let url = Self.availableURL(for: name, in: folder, style: .number)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            result.items.append(url)
            result.undo.insert(.trash(url), at: 0)
        }
    }

    public func rename(_ url: URL, to newName: String) async -> Result {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        return await run([url]) { url, result in
            guard !name.isEmpty, !name.contains("/"), !name.contains(":"), name != ".", name != ".." else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            guard name != url.lastPathComponent else {
                result.items.append(url)
                return
            }
            let destination = url.deletingLastPathComponent().appending(path: name)
            // Allow changing only the letter case on case-insensitive volumes.
            if FileManager.default.fileExists(atPath: destination.path), name.lowercased() != url.lastPathComponent.lowercased() {
                throw CocoaError(.fileWriteFileExists)
            }
            try FileManager.default.moveItem(at: url, to: destination)
            result.items.append(destination)
            result.undo.insert(.move(from: destination, to: url), at: 0)
        }
    }

    public func undo(_ steps: [UndoStep]) async -> [String] {
        let trashItem = trashItem
        return await Task.detached(priority: .userInitiated) {
            var failures: [String] = []
            for step in steps {
                do {
                    switch step {
                    case .move(let from, let to): try FileManager.default.moveItem(at: from, to: to)
                    case .trash(let url): _ = try trashItem(url)
                    case .setTags(let url, let tags): try Self.writeTags(tags, to: url)
                    }
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
            return failures
        }.value
    }

    // MARK: Helpers

    func run(_ urls: [URL], _ body: @escaping @Sendable (URL, inout Result) throws -> Void) async -> Result {
        await Task.detached(priority: .userInitiated) {
            var result = Result()
            for url in urls {
                do {
                    try body(url, &result)
                } catch {
                    result.failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            return result
        }.value
    }

    enum NamingStyle {
        /// "name copy.ext", "name copy 2.ext" (Finder's Duplicate)
        case copy
        /// "name 2.ext", "name 3.ext" (keep both)
        case number
    }

    static func availableURL(for name: String, in folder: URL, style: NamingStyle) -> URL {
        let candidate = folder.appending(path: name)
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        if style == .number, !exists(candidate) { return candidate }
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        func named(_ stem: String) -> URL { folder.appending(path: ext.isEmpty ? stem : "\(stem).\(ext)") }
        if style == .copy {
            let first = named("\(base) \(String(localized: "copy"))")
            if !exists(first) { return first }
        }
        for index in 2... {
            let url = named(style == .copy ? "\(base) \(String(localized: "copy")) \(index)" : "\(base) \(index)")
            if !exists(url) { return url }
        }
        return candidate
    }

    static func samePath(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
