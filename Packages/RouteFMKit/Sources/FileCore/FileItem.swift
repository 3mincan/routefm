import Foundation
import UniformTypeIdentifiers

/// A single entry in a directory listing.
public struct FileItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }

    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isHidden: Bool
    public let isPackage: Bool
    /// Logical size in bytes; `nil` for directories.
    public let size: Int64?
    public let modificationDate: Date?
    public let contentType: String?
    /// The bundle's version, like Finder's Version column; `nil` for most files.
    public let version: String?
    /// Finder comments, which macOS stores in the item's extended attributes.
    public let comments: String?
    public let creationDate: Date?
    /// When the item was moved into its folder.
    public let dateAdded: Date?
    /// When the item was last opened.
    public let lastOpenedDate: Date?

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        isHidden: Bool = false,
        isPackage: Bool = false,
        size: Int64? = nil,
        modificationDate: Date? = nil,
        contentType: String? = nil,
        version: String? = nil,
        comments: String? = nil,
        creationDate: Date? = nil,
        dateAdded: Date? = nil,
        lastOpenedDate: Date? = nil
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.isPackage = isPackage
        self.size = size
        self.modificationDate = modificationDate
        self.contentType = contentType
        self.version = version
        self.comments = comments
        self.creationDate = creationDate
        self.dateAdded = dateAdded
        self.lastOpenedDate = lastOpenedDate
    }

    /// Directories the user navigates into (packages such as `.app` behave like files).
    public var isNavigable: Bool { isDirectory && !isPackage }
}

extension FileItem {
    static let resourceKeys: [URLResourceKey] = [
        .nameKey, .isDirectoryKey, .isHiddenKey, .isPackageKey,
        .fileSizeKey, .contentModificationDateKey, .contentTypeKey,
        .creationDateKey, .addedToDirectoryDateKey, .contentAccessDateKey,
    ]

    /// - Parameter readsFinderMetadata: also read the bundle version and Finder comment. Directory
    ///   listings want them; background walks (search, index) skip the extra work.
    public init(url: URL, readsFinderMetadata: Bool = true) throws {
        let values = try url.resourceValues(forKeys: Set(Self.resourceKeys))
        let isDirectory = values.isDirectory ?? false
        let isPackage = values.isPackage ?? false
        self.init(
            url: url,
            name: values.name ?? url.lastPathComponent,
            isDirectory: isDirectory,
            isHidden: values.isHidden ?? url.lastPathComponent.hasPrefix("."),
            isPackage: isPackage,
            size: isDirectory ? nil : values.fileSize.map(Int64.init),
            modificationDate: values.contentModificationDate,
            contentType: values.contentType?.identifier,
            version: readsFinderMetadata ? Self.bundleVersion(of: url, isPackage: isPackage) : nil,
            comments: readsFinderMetadata ? Self.finderComment(of: url) : nil,
            creationDate: values.creationDate,
            dateAdded: values.addedToDirectoryDate,
            lastOpenedDate: values.contentAccessDate
        )
    }

    /// What Finder's Version column shows for a bundle (an app's short version string).
    private static func bundleVersion(of url: URL, isPackage: Bool) -> String? {
        guard isPackage else { return nil }
        let version = Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String
        return version?.isEmpty == false ? version : nil
    }

    /// Finder comments are a plist string in this extended attribute; most items don't have one.
    private static func finderComment(of url: URL) -> String? {
        let attribute = "com.apple.metadata:kMDItemFinderComment"
        let path = url.path(percentEncoded: false)
        let length = getxattr(path, attribute, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        var data = Data(count: length)
        let read = data.withUnsafeMutableBytes { buffer in
            getxattr(path, attribute, buffer.baseAddress, length, 0, 0)
        }
        guard read == length,
              let comment = try? PropertyListSerialization.propertyList(from: data, format: nil) as? String
        else { return nil }
        return comment.isEmpty ? nil : comment
    }
}
