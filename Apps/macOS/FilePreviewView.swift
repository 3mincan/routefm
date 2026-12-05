import FileCore
import Quartz
import SwiftUI

/// Quick Look preview of the selected file: images, videos, audio, PDFs, documents, text.
struct FilePreviewView: View {
    let item: FileItem?

    var body: some View {
        if let item, !item.isNavigable {
            VStack(spacing: 0) {
                QuickLookView(url: item.url)
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.headline).lineLimit(2)
                    Text("\(item.formattedSize) · \(item.formattedDate)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
        } else {
            ContentUnavailableView("No Preview", systemImage: "eye.slash", description: Text("Select a file to preview it."))
        }
    }
}

struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url {
            view.previewItem = url as NSURL
        }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}
