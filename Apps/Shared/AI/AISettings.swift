import AICore
import Foundation

/// The AI configuration from Settings, read when a command runs (key from the Keychain).
struct AISettings {
    let provider: AIProvider
    let format: APIFormat
    let baseURL: String
    let model: String
    let permissions: AIPermissions

    static func current(_ defaults: UserDefaults = .standard) -> AISettings {
        let provider = defaults.string(forKey: SettingsKey.aiProvider).flatMap(AIProvider.init(stored:)) ?? .anthropic
        let endpoint = provider.defaultEndpoint ?? (
            defaults.string(forKey: SettingsKey.aiCustomBaseURL) ?? "",
            defaults.string(forKey: SettingsKey.aiCustomFormat).flatMap(APIFormat.init) ?? .chatCompletions
        )
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        return AISettings(
            provider: provider,
            format: endpoint.format,
            baseURL: endpoint.baseURL,
            model: defaults.string(forKey: modelKey(for: provider)).flatMap { $0.isEmpty ? nil : $0 }
                ?? (provider == .anthropic ? AIProvider.anthropicDefaultModel : ""),
            permissions: AIPermissions(
                createFolders: bool(SettingsKey.aiAllowsCreateFolders, true),
                moveAndRename: bool(SettingsKey.aiAllowsMoveAndRename, true),
                moveToTrash: bool(SettingsKey.aiAllowsTrash, true),
                includeSubfolders: bool(SettingsKey.aiIncludesSubfolders, false)
            )
        )
    }

    static func modelKey(for provider: AIProvider) -> String {
        switch provider {
        case .anthropic: SettingsKey.aiAnthropicModel
        case .openAI: SettingsKey.aiOpenAIModel
        case .custom: SettingsKey.aiCustomModel
        }
    }

    func makeModel() throws -> any PlanningModel {
        try PlanningModels.make(provider: provider, format: format, baseURL: baseURL, model: model, apiKey: APIKeyStore().key(for: provider))
    }
}
