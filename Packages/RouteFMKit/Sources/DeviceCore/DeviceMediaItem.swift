import Foundation
import UniformTypeIdentifiers

/// A photo, video or other file stored on a connected device.
public struct DeviceMediaItem: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case photo
        case video
        case other
    }

    public let id: String
    public let name: String
    public let contentType: UTType?
    public let size: Int64
    /// Capture date (EXIF) when known, otherwise the file's creation date.
    public let creationDate: Date?
    /// Length in seconds for videos.
    public let duration: TimeInterval?
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(
        id: String,
        name: String,
        contentType: UTType?,
        size: Int64,
        creationDate: Date?,
        duration: TimeInterval? = nil,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0
    ) {
        self.id = id
        self.name = name
        self.contentType = contentType
        self.size = size
        self.creationDate = creationDate
        self.duration = duration
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var kind: Kind {
        guard let contentType else { return .other }
        if contentType.conforms(to: .audiovisualContent) { return .video }
        if contentType.conforms(to: .image) { return .photo }
        return .other
    }
}

extension Sequence<DeviceMediaItem> {
    /// Camera-roll order: newest first, undated items last, ties broken by name.
    public func newestFirst() -> [DeviceMediaItem] {
        sorted { a, b in
            switch (a.creationDate, b.creationDate) {
            case let (x?, y?) where x != y: x > y
            case (_?, nil): true
            case (nil, _?): false
            default: a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }
}
