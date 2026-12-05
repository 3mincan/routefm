import FileCore
import SwiftUI

/// A file or folder in a list: thumbnail or symbol, name, and size · date.
struct FileRow: View {
    let item: FileItem

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if item.url.isFileURL, !item.isDirectory {
                    FileThumbnail(url: item.url, systemImage: item.systemImage)
                } else {
                    Image(systemName: item.systemImage)
                        .font(.title2)
                        .foregroundStyle(item.isDirectory ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(2)
                Text(item.isDirectory ? item.formattedDate : "\(item.formattedSize) · \(item.formattedDate)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
