import SwiftUI
import UIKit

/// The Settings tab: AI provider, theme, language (in the system Settings app) and file list options.
struct SettingsView: View {
    @AppStorage(SettingsKey.theme) private var theme = AppTheme.system
    @Environment(\.themePalette) private var palette

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        AISettingsView()
                            .navigationTitle("AI")
                    } label: {
                        Label("AI", systemImage: "sparkles")
                    }
                }
                Section("Theme") {
                    ThemePicker(selection: $theme)
                }
                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        LabeledContent("Language", value: Locale.current.localizedString(forLanguageCode: Bundle.main.preferredLocalizations.first ?? "en") ?? "")
                    }
                } footer: {
                    Text("RouteFM follows your iPhone’s language. To use another one, choose it in Settings › RouteFM › Language.")
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .themedList(palette)
            .navigationTitle("Settings")
        }
    }
}
