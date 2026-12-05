import Foundation

/// A Trash for places that have none — on iPhone, RouteFM's own folder and most local storage. Items go to
/// the system Trash where the volume has one (iCloud Drive, Macs); elsewhere they move into RouteFM's own
/// trash folder, so Undo can still bring them back, and are deleted for good after `retention`.
public struct AppTrash: Sendable {
    public static let standard = AppTrash()

    /// Each trashed item sits in its own `<UUID>/` folder, dated by when it was trashed.
    public let folder: URL
    public let retention: TimeInterval

    public init(folder: URL = URL.libraryDirectory.appending(path: "RouteFM Trash", directoryHint: .isDirectory),
                retention: TimeInterval = 30 * 24 * 60 * 60) {
        self.folder = folder
        self.retention = retention
    }

    /// For `FileOperations(trash:)` and `PlanExecutor(trash:)`.
    public var trash: @Sendable (URL) throws -> URL {
        { url in try moveToTrash(url) }
    }

    public func moveToTrash(_ url: URL, systemTrash: (URL) throws -> URL = FileOperations.systemTrash) throws -> URL {
        if let trashed = try? systemTrash(url) { return trashed }
        let holder = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
        let target = holder.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.moveItem(at: url, to: target)
        } catch {
            try? FileManager.default.removeItem(at: holder)
            throw error
        }
        return target
    }

    /// Deletes items trashed longer ago than `retention`.
    public func purge(now: Date = .now) {
        let fileManager = FileManager.default
        guard let holders = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]) else { return }
        for holder in holders {
            let created = (try? holder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if now.timeIntervalSince(created) > retention {
                try? fileManager.removeItem(at: holder)
            }
        }
    }
}
