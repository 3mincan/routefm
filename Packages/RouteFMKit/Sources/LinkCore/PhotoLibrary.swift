#if os(iOS)
import Foundation
import os
import Photos
import UIKit
import UniformTypeIdentifiers

/// Serves the phone's Photos library (originals, including iCloud-only ones) to the Mac.
public struct PhotoLibrary: LinkLibrary {
    public init() {}

    public func revision() async -> Int {
        LibraryChanges.shared.revision
    }

    /// Asks for Photos access; limited access is enough.
    public static func requestAccess() async -> Bool {
        switch await PHPhotoLibrary.requestAuthorization(for: .readWrite) {
        case .authorized, .limited: true
        default: false
        }
    }

    public func mediaItems() async throws -> [LinkMediaItem] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: options)
        var items: [LinkMediaItem] = []
        items.reserveCapacity(assets.count)
        assets.enumerateObjects { asset, _, _ in
            let resource = Self.originalResource(of: asset)
            items.append(LinkMediaItem(
                id: asset.localIdentifier,
                name: resource?.originalFilename ?? asset.localIdentifier,
                typeIdentifier: resource?.uniformTypeIdentifier,
                creationDate: asset.creationDate,
                duration: asset.mediaType == .video ? asset.duration : nil,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight
            ))
        }
        return items
    }

    public func importFile(at file: URL) async throws {
        let type = UTType(filenameExtension: file.pathExtension)
        let resourceType: PHAssetResourceType
        if type?.conforms(to: .movie) == true {
            resourceType = .video
        } else if type?.conforms(to: .image) == true {
            resourceType = .photo
        } else {
            // Not a LinkError: those close the connection, and this one should only fail the file.
            throw NotMedia()
        }
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = file.lastPathComponent
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: resourceType, fileURL: file, options: options)
        }
    }

    public func thumbnail(for id: String, maxPixelSize: Int) async throws -> Data {
        let asset = try Self.asset(id)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let size = CGSize(width: maxPixelSize, height: maxPixelSize)
        let image: UIImage? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
        guard let data = image?.jpegData(compressionQuality: 0.7) else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    public func exportFile(for id: String) async throws -> URL {
        let asset = try Self.asset(id)
        guard let resource = Self.originalResource(of: asset) else { throw CocoaError(.fileReadNoSuchFile) }
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: resource.originalFilename)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
        return url
    }

    private static func asset(_ id: String) throws -> PHAsset {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return asset
    }

    /// The original photo or video (not the edited render or Live Photo's paired video).
    private static func originalResource(of asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video ? [.video, .fullSizeVideo] : [.photo, .fullSizePhoto]
        return preferred.lazy.compactMap { type in resources.first { $0.type == type } }.first ?? resources.first
    }
}
private struct NotMedia: LocalizedError {
    var errorDescription: String? { String(localized: "Only photos and videos can be added to Photos.") }
}

/// Counts additions and removals in the library (not edits or favourites, which leave the Mac's list as it is).
private final class LibraryChanges: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    static let shared = LibraryChanges()

    private struct State {
        var revision = 0
        var assets: PHFetchResult<PHAsset>
    }

    /// Guards `State`, which `photoLibraryDidChange` updates on a background queue.
    private let state: OSAllocatedUnfairLock<State>

    var revision: Int { state.withLockUnchecked { $0.revision } }

    private override init() {
        state = OSAllocatedUnfairLock(uncheckedState: State(assets: PHAsset.fetchAssets(with: nil)))
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    func photoLibraryDidChange(_ change: PHChange) {
        state.withLockUnchecked { state in
            guard let details = change.changeDetails(for: state.assets) else { return }
            state.assets = details.fetchResultAfterChanges
            let added = details.insertedIndexes?.isEmpty == false
            let removed = details.removedIndexes?.isEmpty == false
            if !details.hasIncrementalChanges || added || removed {
                state.revision += 1
            }
        }
    }
}
#endif
