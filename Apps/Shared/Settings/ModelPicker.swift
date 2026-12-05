import AICore
import SwiftUI

/// Fetches the endpoint's models and lets the user pick one (no typing model names).
struct ModelPicker: View {
    let format: APIFormat
    let baseURL: String
    let apiKey: String?
    @Binding var selection: String
    /// Chosen automatically when nothing is selected yet and the endpoint offers it.
    var preferred: String?

    @State private var models: [ModelCatalog.Model] = []
    @State private var error: String?
    @State private var isLoading = false
    @State private var reload = 0

    var body: some View {
        LabeledContent("Model") {
            HStack {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else if let error {
                    Text(error).foregroundStyle(.red).lineLimit(2)
                } else {
                    Picker("Model", selection: $selection) {
                        if selection.isEmpty { Text("Choose a model").tag("") }
                        if !selection.isEmpty, !models.contains(where: { $0.id == selection }) {
                            Text(selection).tag(selection)
                        }
                        ForEach(models) { model in
                            Text(model.name == model.id ? model.id : "\(model.name) (\(model.id))").tag(model.id)
                        }
                    }
                    .labelsHidden()
                }
                Button("Refresh Models", systemImage: "arrow.clockwise") { reload += 1 }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(isLoading)
            }
        }
        .task(id: "\(format.rawValue)|\(baseURL)|\(apiKey ?? "")|\(reload)") { await load() }
    }

    private func load() async {
        guard !baseURL.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            models = try await ModelCatalog.models(format: format, baseURL: baseURL, apiKey: apiKey)
            error = models.isEmpty ? String(localized: "No models found") : nil
            if selection.isEmpty, let model = models.first(where: { $0.id == preferred }) ?? models.first { selection = model.id }
        } catch {
            models = []
            self.error = error.localizedDescription
        }
    }
}
