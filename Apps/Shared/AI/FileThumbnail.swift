import QuickLookThumbnailing
import SwiftUI

/// A Quick Look thumbnail (photos, videos, documents), falling back to a symbol.
struct FileThumbnail: View {
    let url: URL
    let systemImage: String
    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        // The image fills the space it is given and is cropped to it: as the view itself, a wide
        // thumbnail would report its own width and spill over the text beside it.
        Color.clear
            .overlay(alignment: .top) {  // a document's first lines, not the middle of its page
                if let image {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: systemImage)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: 4))
            .accessibilityHidden(true)
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 80, height: 80), scale: displayScale, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
            }
    }
}
