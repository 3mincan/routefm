import DeviceCore
import SwiftUI

/// A phone item's thumbnail (fetched once from the device), or a photo/video symbol.
struct PhoneThumbnail: View {
    let phone: PhoneBrowser
    let item: DeviceMediaItem
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: item.kind == .video ? "video" : "photo").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
        .task(id: item.id) {
            image = await phone.thumbnail(for: item.id).flatMap(NSImage.init(data:))
        }
    }
}
