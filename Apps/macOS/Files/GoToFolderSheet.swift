import FileCore
import SwiftUI

/// Go ▸ Go to Folder… (⇧⌘G): type a path; "~" is the home folder.
struct GoToFolderSheet: View {
    let onGo: (URL) -> Void
    @State private var path = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Go to Folder").font(.headline)
            TextField("Path", text: $path, prompt: Text("~/Documents"))
                .textFieldStyle(.roundedBorder)
                .frame(width: 380)
                .onSubmit(go)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Go", action: go)
                    .keyboardShortcut(.defaultAction)
                    .disabled(path.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding()
    }

    private func go() {
        var text = path.trimmingCharacters(in: .whitespaces)
        if text == "~" || text.hasPrefix("~/") {
            text = UserDirectories.home.path(percentEncoded: false) + text.dropFirst(text == "~" ? 1 : 2)
        }
        guard !text.isEmpty else { return }
        onGo(URL(filePath: text, directoryHint: .isDirectory))
        dismiss()
    }
}
