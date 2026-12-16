import RemoteCore
import SwiftUI

@main
struct RouteFMApp: App {
    @State private var model = AppModel()
    @AppStorage(SettingsKey.enabledPaneKinds) private var enabledKinds = ""

    init() {
        Self.forgetRemoteLoginTerminal()
    }

    /// The Terminal once logged in to this Mac over Remote Login (needed only while the app was sandboxed)
    /// and kept the user's Mac password in the Keychain. The shell now runs directly, so that login is removed.
    private static func forgetRemoteLoginTerminal() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migration.removedRemoteLoginTerminal") else { return }
        RemoteSecretStore().delete(for: UUID(uuidString: "5B3F0C9E-2D41-4E7A-9C3B-7A1E5D2F8C60")!)
        defaults.removeObject(forKey: "general.terminalMode")
        defaults.removeObject(forKey: "terminal.thisMac.hostKey")
        defaults.set(true, forKey: "migration.removedRemoteLoginTerminal")
    }

    var body: some Scene {
        WindowGroup {
            DualPaneView()
                .environment(model)
                .frame(minWidth: 700, minHeight: 500)
                .themedWindow()
                #if DEBUG
                .task { await ScreenshotMode.runIfRequested(model) }
                #endif
        }
        .commands {
            FinderCommands(model: model)
            CommandGroup(after: .sidebar) {
                Button("Switch Panel") { model.toggleActivePanel() }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Toggle Preview") { model.activePane.isPreviewVisible.toggle() }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                Button("Ask AI…") {
                    model.activePane.isAICommandVisible = true
                }
                .keyboardShortcut("k", modifiers: .command)
                Divider()
                ForEach(Array(PaneKind.enabled(enabledKinds).enumerated()), id: \.element) { index, kind in
                    Button("Show \(kind.title)") { model.activePane.kind = kind }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
        }

        Window("Phone Transfer", id: PhoneTransferWindow.id) {
            PhoneTransferWindow()
                .environment(model)
                .themedWindow()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .windowLevel(.floating)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Settings {
            SettingsView()
                .themedWindow()
        }
    }
}
