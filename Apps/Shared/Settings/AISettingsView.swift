import AICore
import SwiftUI

struct AISettingsView: View {
    @AppStorage(SettingsKey.aiProvider) private var provider = AIProvider.anthropic
    @AppStorage(SettingsKey.aiAnthropicModel) private var anthropicModel = ""
    @AppStorage(SettingsKey.aiOpenAIModel) private var openAIModel = ""
    @AppStorage(SettingsKey.aiCustomModel) private var customModel = ""
    @AppStorage(SettingsKey.aiCustomBaseURL) private var customBaseURL = ""
    @AppStorage(SettingsKey.aiCustomFormat) private var customFormat = APIFormat.chatCompletions
    @AppStorage(SettingsKey.aiAllowsCreateFolders) private var allowsCreateFolders = true
    @AppStorage(SettingsKey.aiAllowsMoveAndRename) private var allowsMoveAndRename = true
    @AppStorage(SettingsKey.aiAllowsTrash) private var allowsTrash = true
    @AppStorage(SettingsKey.aiIncludesSubfolders) private var includesSubfolders = false
    @State private var isConfiguringCustom = false
    /// The saved key for `provider`, kept in state so saving or removing one redraws the model list.
    /// (Reading the Keychain in `body` alone gives SwiftUI nothing to watch.)
    @State private var apiKey: String?

    private let keys = APIKeyStore()

    var body: some View {
        Form {
            Picker("Provider", selection: $provider) {
                ForEach(AIProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .onChange(of: provider) { _, newValue in
                if newValue == .custom, customBaseURL.isEmpty { isConfiguringCustom = true }
            }

            switch provider {
            case .anthropic, .openAI:
                APIKeyField(provider: provider) { loadKey() }
                if let endpoint = provider.defaultEndpoint, let key = apiKey {
                    ModelPicker(format: endpoint.format, baseURL: endpoint.baseURL, apiKey: key, selection: modelBinding,
                                preferred: provider == .anthropic ? AIProvider.anthropicDefaultModel : nil)
                        .id(key)
                } else {
                    LabeledContent("Model") {
                        Text("Add an API key to choose a model").foregroundStyle(.secondary)
                    }
                }
            case .custom:
                LabeledContent("Endpoint") {
                    Text(customBaseURL.isEmpty ? String(localized: "Not set") : "\(customBaseURL)  ·  \(customFormat.displayName)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                LabeledContent("Model") {
                    Text(customModel.isEmpty ? String(localized: "Not set") : customModel).foregroundStyle(.secondary)
                }
                Button("Configure…") { isConfiguringCustom = true }
            }
            ConnectionTestRow(provider: provider)

            Section {
                Toggle("Create folders", isOn: $allowsCreateFolders)
                Toggle("Move and rename", isOn: $allowsMoveAndRename)
                Toggle("Move to Trash", isOn: $allowsTrash)
                Toggle("Include subfolders", isOn: $includesSubfolders)
            } header: {
                Text("The AI May")
            } footer: {
                Text("The AI only proposes changes inside the folder you run it in; you review every plan before anything happens, and items moved to the Trash can be restored with ⌘Z. It declines anything else.")
            }

            Section("Privacy") {
                Text(Self.cloudNote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: loadKey)
        .onChange(of: provider) { loadKey() }
        .onReceive(NotificationCenter.default.publisher(for: APIKeyStore.didChangeNotification)) { _ in loadKey() }
        .sheet(isPresented: $isConfiguringCustom) {
            CustomProviderSheet()
        }
    }

    #if os(macOS)
    private static let cloudNote: LocalizedStringKey = "File names, sizes and dates in the folder are sent to the provider. File contents never are; photos are compared on this Mac."
    #else
    private static let cloudNote: LocalizedStringKey = "File names, sizes and dates in the folder are sent to the provider. File contents never are; photos are compared on this device."
    #endif

    private func loadKey() {
        apiKey = provider.needsAPIKey ? keys.key(for: provider) : nil
    }

    private var modelBinding: Binding<String> {
        provider == .openAI ? $openAIModel : $anthropicModel
    }
}
