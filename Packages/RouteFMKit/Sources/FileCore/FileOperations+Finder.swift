import Foundation

/// The rest of Finder's file context menu: Make Alias, New Folder with Selection, Compress and Tags.
/// Each returns the steps that undo it, like the operations in `FileOperations`.
extension FileOperations {
    /// Make Alias: a Finder alias named "name alias" ("name alias 2", …) next to each original.
    public func makeAlias(_ urls: [URL]) async -> Result {
        await run(urls) { url, result in
            let folder = url.deletingLastPathComponent()
            let alias = Self.availableURL(appending: " " + String(localized: "alias"), to: url.lastPathComponent, in: folder)
            let data = try url.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
            try URL.writeBookmarkData(data, to: alias)
            result.items.append(alias)
            result.undo.insert(.trash(alias), at: 0)
        }
    }

    /// New Folder with Selection: a "New Folder With Items" folder beside the items, holding them.
    public func newFolder(with urls: [URL], name: String = String(localized: "New Folder With Items")) async -> Result {
        guard let first = urls.first else { return Result() }
        let parent = first.deletingLastPathComponent()
        return await run([parent]) { parent, result in
            let folder = Self.availableURL(for: name, in: parent, style: .number)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            var undo: [UndoStep] = []
            for url in urls {
                let destination = folder.appending(path: url.lastPathComponent)
                do {
                    try FileManager.default.moveItem(at: url, to: destination)
                    undo.append(.move(from: destination, to: url))
                } catch {
                    result.failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            result.items.append(folder)
            // Move the items back out, then put the (now empty) folder in the Trash.
            result.undo = undo + [.trash(folder)]
        }
    }

    /// Adds or removes one tag on every item; undo restores each item's earlier tags.
    public func setTag(_ tag: String, on urls: [URL], enabled: Bool) async -> Result {
        await run(urls) { url, result in
            let old = try Self.readTags(of: url)
            result.items.append(url)
            var new = old.filter { $0 != tag }
            if enabled { new.append(tag) }
            guard new != old else { return }
            try Self.writeTags(new, to: url)
            result.undo.insert(.setTags(url, old), at: 0)
        }
    }

    /// Finder tag names on an item, in the order Finder shows them.
    public static func readTags(of url: URL) throws -> [String] {
        #if os(macOS)
        try url.resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []
        #else
        []
        #endif
    }

    static func writeTags(_ tags: [String], to url: URL) throws {
        #if os(macOS)
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }

    #if os(macOS)
    /// Compress: one item becomes "name.zip" beside it, several become "Archive.zip", as Finder names them.
    /// The archive is written by `ditto`, which keeps extended attributes and resource forks like Archive Utility.
    public func compress(_ urls: [URL]) async -> Result {
        guard let first = urls.first else { return Result() }
        let folder = first.deletingLastPathComponent()
        let name = urls.count == 1 ? first.lastPathComponent + ".zip" : String(localized: "Archive") + ".zip"
        return await run([folder]) { folder, result in
            let archive = Self.availableURL(for: name, in: folder, style: .number)
            if urls.count == 1 {
                try Self.ditto(["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, archive.path])
            } else {
                // `ditto` archives one folder's contents, so the items are cloned into a staging folder first.
                let staging = FileManager.default.temporaryDirectory.appending(path: "Compress-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: staging) }
                for url in urls {
                    try FileManager.default.copyItem(at: url, to: staging.appending(path: url.lastPathComponent))
                }
                try Self.ditto(["-c", "-k", "--sequesterRsrc", staging.path, archive.path])
            }
            result.items.append(archive)
            result.undo.insert(.trash(archive), at: 0)
        }
    }

    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw CocoaError(.fileWriteUnknown, userInfo: message.isEmpty ? [:] : [NSLocalizedDescriptionKey: message])
        }
    }
    #endif

    /// "name alias", "name alias 2", …: the suffix goes after the whole name, extension included, as Finder does.
    static func availableURL(appending suffix: String, to name: String, in folder: URL) -> URL {
        let base = name + suffix
        let first = folder.appending(path: base)
        guard FileManager.default.fileExists(atPath: first.path) else { return first }
        for index in 2... {
            let url = folder.appending(path: "\(base) \(index)")
            if !FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return first
    }
}
