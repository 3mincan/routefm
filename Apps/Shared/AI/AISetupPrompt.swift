import AICore
import SwiftUI

/// Shown in an AI bar while the chosen provider can't be used yet (no API key, or no endpoint for
/// "Other…"), with a button that opens Settings › AI with the key field focused.
struct AISetupPrompt: View {
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #else
    @State private var showsSettings = false
    #endif

    var body: some View {
        HStack(spacing: 8) {
            Label("To use AI, add an API key in Settings.", systemImage: "key")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Add API Key…", action: open)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        #if os(iOS)
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                AISettingsView()
                    .navigationTitle("AI")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsSettings = false }
                        }
                    }
            }
        }
        #endif
    }

    private func open() {
        #if os(macOS)
        UserDefaults.standard.set(SettingsTab.ai.rawValue, forKey: SettingsKey.settingsTab)
        openSettings()
        #else
        showsSettings = true
        #endif
    }
}

/// The Settings window's tabs, remembered so a link can open a given one.
enum SettingsTab: String {
    case general, appearance, ai
}

extension AISettings {
    /// Whether the chosen provider still needs an API key (or, for "Other…", an endpoint and model).
    static func needsSetup(_ defaults: UserDefaults = .standard) -> Bool {
        let settings = current(defaults)
        switch settings.provider {
        case .anthropic, .openAI:
            return APIKeyStore().key(for: settings.provider)?.isEmpty ?? true
        case .custom:
            return settings.baseURL.isEmpty || settings.model.isEmpty
        }
    }
}
