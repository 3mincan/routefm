import FileCore
import Foundation
import UniformTypeIdentifiers

extension FileItem {
    var systemImage: String {
        if isNavigable { return "folder.fill" }
        if isPackage { return "shippingbox.fill" }
        return "doc"
    }

    var formattedSize: String {
        guard let size else { return "—" }
        return size.formatted(.byteCount(style: .file))
    }

    var kindDescription: String {
        if isNavigable { return String(localized: "Folder") }
        return contentType.flatMap { UTType($0)?.localizedDescription } ?? String(localized: "Document")
    }

    var formattedDate: String { formatted(modificationDate) }
    var formattedCreationDate: String { formatted(creationDate) }
    var formattedDateAdded: String { formatted(dateAdded) }
    var formattedLastOpened: String { formatted(lastOpenedDate) }

    var formattedVersion: String {
        guard let version, !version.isEmpty else { return "—" }
        return version
    }

    var formattedComments: String {
        guard let comments, !comments.isEmpty else { return "—" }
        return comments
    }

    private func formatted(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? "—"
    }
}
