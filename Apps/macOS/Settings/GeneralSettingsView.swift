import FileCore
import RemoteCore
import SwiftUI

struct GeneralSettingsView: View {
    @AppStorage(SettingsKey.startFolder) private var startFolder = StartFolder.home
    @AppStorage(SettingsKey.showsHiddenFiles) private var showsHiddenFiles = false
    @AppStorage(SettingsKey.terminalFontSize) private var terminalFontSize = 12.0
    @AppStorage(SettingsKey.terminalShell) private var terminalShell = ""
    @AppStorage(SettingsKey.terminalFontFamily) private var terminalFontFamily = ""
    @AppStorage(SettingsKey.enabledPaneKinds) private var enabledKinds = ""
    @State private var language = AppLanguage.current
    /// The language this launch uses; a different choice needs a restart.
    @State private var launchedLanguage = AppLanguage.current
    @State private var shells: [String] = []
    @State private var monospacedFamilies: [String] = []

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: $language) {
                    Text("Same as Mac").tag(AppLanguage.system)
                    Divider()
                    ForEach(AppLanguage.allCases.dropFirst()) { language in
                        Text(verbatim: language.nativeName).tag(language)
                    }
                }
                .onChange(of: language) { language.apply() }
                if language != launchedLanguage {
                    LabeledContent {
                        Button("Restart Now") { AppLanguage.relaunch() }
                    } label: {
                        Text("RouteFM uses the new language after a restart.")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Picker("New windows open", selection: $startFolder) {
                Text("Home Folder").tag(StartFolder.home)
                Text("Last Used Folders").tag(StartFolder.lastUsed)
            }
            Toggle("Show hidden files by default", isOn: $showsHiddenFiles)

            Section {
                ForEach(PaneKind.allCases) { kind in
                    Toggle(isOn: isEnabled(kind)) {
                        Label(kind.title, systemImage: kind.systemImage)
                    }
                    .disabled(kind == .files)
                }
            } header: {
                Text("Pane Types")
            } footer: {
                Text("Choose what each pane can show. Files is always available.")
            }

            Section {
                Picker("Shell", selection: $terminalShell) {
                    Text("Login shell (\(UserDirectories.loginShell))").tag("")
                    ForEach(shells.dropFirst(), id: \.self) { shell in
                        Text(shell).tag(shell)
                    }
                }
                Picker("Font", selection: $terminalFontFamily) {
                    Text("System Monospaced").tag("")
                    ForEach(monospacedFamilies, id: \.self) { family in
                        Text(family).font(.custom(family, size: 13)).tag(family)
                    }
                }
                LabeledContent("Font size") {
                    Stepper(value: $terminalFontSize, in: 9 ... 24, step: 1) {
                        Text(terminalFontSize, format: .number)
                            .monospacedDigit()
                    }
                }
            } header: {
                Text("Terminal")
            }
        }
        .formStyle(.grouped)
        .task {
            shells = ShellLaunch.availableShells()
            monospacedFamilies = NSFontManager.shared.availableFontFamilies.filter { family in
                NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12)?.isFixedPitch == true
            }
        }
    }

    private func isEnabled(_ kind: PaneKind) -> Binding<Bool> {
        Binding {
            PaneKind.enabled(enabledKinds).contains(kind)
        } set: { isOn in
            var kinds = Set(PaneKind.enabled(enabledKinds))
            if isOn { kinds.insert(kind) } else { kinds.remove(kind) }
            enabledKinds = PaneKind.storing(kinds)
        }
    }
}
