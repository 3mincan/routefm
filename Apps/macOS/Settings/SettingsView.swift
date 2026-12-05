import SwiftUI

/// The Settings window (⌘,).
struct SettingsView: View {
    @AppStorage(SettingsKey.settingsTab) private var tab = SettingsTab.general.rawValue

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general.rawValue) {
                GeneralSettingsView()
            }
            Tab("Appearance", systemImage: "paintbrush", value: SettingsTab.appearance.rawValue) {
                AppearanceSettingsView()
            }
            Tab("AI", systemImage: "sparkles", value: SettingsTab.ai.rawValue) {
                AISettingsView()
            }
        }
        .scenePadding()
        .frame(width: 520)
    }
}
