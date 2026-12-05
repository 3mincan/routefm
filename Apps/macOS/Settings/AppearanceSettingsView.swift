import SwiftUI

struct AppearanceSettingsView: View {
    @AppStorage(SettingsKey.theme) private var theme = AppTheme.system
    @AppStorage(SettingsKey.density) private var density = ListDensity.regular
    @AppStorage(SettingsKey.textSize) private var textSize = TextSize.medium
    @AppStorage(SettingsKey.columns) private var columns = FileColumn.stored(from: FileColumn.defaultSelection)
    @AppStorage(SettingsKey.opensPreview) private var opensPreview = false

    var body: some View {
        Form {
            Section("Theme") {
                ThemePicker(selection: $theme)
            }

            Section("File Lists") {
                Picker("Density", selection: $density) {
                    Text("Compact").tag(ListDensity.compact)
                    Text("Regular").tag(ListDensity.regular)
                }
                Picker("Text size", selection: $textSize) {
                    Text("Small").tag(TextSize.small)
                    Text("Medium").tag(TextSize.medium)
                    Text("Large").tag(TextSize.large)
                }
                ForEach(FileColumn.allCases.filter(\.canHide)) { column in
                    Toggle(column.settingTitle, isOn: binding(for: column))
                }
            }

            Section("Preview") {
                Toggle("Open the preview in new panes", isOn: $opensPreview)
            }
        }
        .formStyle(.grouped)
    }

    private var selection: Set<FileColumn> { FileColumn.selection(from: columns) }

    private func binding(for column: FileColumn) -> Binding<Bool> {
        Binding(
            get: { selection.contains(column) },
            set: { isOn in
                var next = selection
                if isOn { next.insert(column) } else { next.remove(column) }
                columns = FileColumn.stored(from: next)
            }
        )
    }
}
