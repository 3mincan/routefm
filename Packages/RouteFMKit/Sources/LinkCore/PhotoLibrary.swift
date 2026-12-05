#if os(iOS)
import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

/// Serves the phone's Photos library (originals, including iCloud-only ones) to the Mac.
public struct PhotoLibrary: LinkLibrary {
    public init() {}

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
#endif
