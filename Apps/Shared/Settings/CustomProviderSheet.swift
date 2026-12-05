import AICore
import SwiftUI

/// "Other…" provider: base URL, API key and format; models are fetched from the endpoint to choose from.
struct CustomProviderSheet: View {
    @AppStorage(SettingsKey.aiCustomBaseURL) private var savedBaseURL = ""
    @AppStorage(SettingsKey.aiCustomFormat) private var savedFormat = APIFormat.chatCompletions
    @AppStorage(SettingsKey.aiCustomModel) private var savedModel = ""
    @Environment(\.dismiss) private var dismiss

    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var format = APIFormat.chatCompletions
    @State private var model = ""
    /// Model loading waits until the user asks, so typing a URL doesn't fire requests.
    @State private var endpointToLoad: (baseURL: String, format: APIFormat, key: String)?

    private let keys = APIKeyStore()

    var body: some View {
        FormSheet(title: String(localized: "Other Provider"), confirmTitle: String(localized: "Save"),
                  canConfirm: !model.isEmpty && endpointToLoad != nil, onConfirm: save) {
            Form {
                TextField("API URL", text: $baseURL, prompt: Text("https://api.example.com/v1"))
                    .urlField()
                SecureField("API key", text: $apiKey, prompt: Text("Optional for local servers"))
                Picker("API format", selection: $format) {
                    ForEach(APIFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                if let endpoint = endpointToLoad {
                    ModelPicker(format: endpoint.format, baseURL: endpoint.baseURL, apiKey: endpoint.key, selection: $model)
                } else {
                    LabeledContent("Model") {
                        Button("Fetch Models") { fetch() }
                            .disabled(URL(string: baseURL)?.scheme?.hasPrefix("http") != true)
                    }
                }
            }
            .formStyle(.grouped)
            .onChange(of: baseURL) { endpointToLoad = nil }
            .onChange(of: format) { endpointToLoad = nil }
            .onChange(of: apiKey) { endpointToLoad = nil }
        }
        .onAppear {
            baseURL = savedBaseURL
            format = savedFormat
            model = savedModel
            apiKey = keys.key(for: .custom) ?? ""
            if !baseURL.isEmpty { fetch() }
        }
    }

    private func fetch() {
        endpointToLoad = (baseURL.trimmingCharacters(in: .whitespaces), format, apiKey)
    }

    private func save() {
        savedBaseURL = baseURL.trimmingCharacters(in: .whitespaces)
        savedFormat = format
        savedModel = model
        if apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
            keys.delete(for: .custom)
        } else {
            try? keys.save(apiKey, for: .custom)
        }
        dismiss()
    }
}
