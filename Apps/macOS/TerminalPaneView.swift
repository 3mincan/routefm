import AppKit
import FileCore
import SwiftTerm
import SwiftUI

/// A shell session that outlives the SwiftUI view, so switching a pane away and back keeps it running.
///
/// The shell is the user's own (Settings › General › Terminal), started with their real home folder, so
/// `~/.zshrc`, Oh My Zsh, git, Homebrew and downloaded tools work as in Terminal.app: the Mac app is
/// unsandboxed, so the shell has the user's own permissions.
@MainActor
@Observable
final class TerminalSession: NSObject, LocalProcessTerminalViewDelegate {
    private(set) var view: LocalProcessTerminalView?
    private(set) var exitCode: Int32??
    /// Bumped on restart so SwiftUI hosts the new terminal view.
    private(set) var generation = 0
    @ObservationIgnored private var palette: ThemePalette?

    static var font: NSFont {
        let defaults = UserDefaults.standard
        let size = defaults.object(forKey: SettingsKey.terminalFontSize) as? Double ?? 12
        if let family = defaults.string(forKey: SettingsKey.terminalFontFamily), !family.isEmpty,
           let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            return font
        }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func applyFont() {
        view?.font = Self.font
    }

    /// The theme's background, text, cursor and 16 ANSI colours; the standard Terminal colours without one.
    func apply(_ palette: ThemePalette?) {
        self.palette = palette
        guard let view else { return }
        view.nativeBackgroundColor = palette?.background.nsColor ?? .textBackgroundColor
        view.nativeForegroundColor = palette?.text.nsColor ?? .textColor
        view.caretColor = palette?.accent.nsColor ?? .controlAccentColor
        view.selectedTextBackgroundColor = (palette?.accent.nsColor ?? .controlAccentColor).withAlphaComponent(0.35)
        view.installColors(palette?.ansi.map(\.terminalColor) ?? SwiftTerm.Color.terminalAppColors)
    }

    func restart(in directory: URL?) {
        view?.terminate()
        view = nil
        exitCode = nil
        generation += 1
        _ = start(in: directory)
    }

    func start(in directory: URL?) -> TerminalView {
        if let view { return view }
        let view = LocalProcessTerminalView(frame: .zero)
        view.processDelegate = self
        view.font = Self.font
        self.view = view
        apply(palette)

        let launch = ShellLaunch(shell: UserDefaults.standard.string(forKey: SettingsKey.terminalShell))
        view.startProcess(
            executable: launch.executable,
            args: launch.arguments,
            environment: launch.environment.map { "\($0.key)=\($0.value)" },
            execName: launch.execName,
            currentDirectory: (directory ?? UserDirectories.home).path(percentEncoded: false)
        )
        return view
    }

    // MARK: LocalProcessTerminalViewDelegate

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        MainActor.assumeIsolated {
            // A shell ended by Restart belongs to the old view; only the current one shows "Shell Exited".
            guard source === self.view else { return }
            self.exitCode = .some(exitCode)
        }
    }
}

struct TerminalPaneView: View {
    @Environment(\.themePalette) private var palette
    let session: TerminalSession
    let startDirectory: URL?
    @AppStorage(SettingsKey.terminalFontSize) private var fontSize = 12.0
    @AppStorage(SettingsKey.terminalFontFamily) private var fontFamily = ""
    @AppStorage(SettingsKey.terminalShell) private var shell = ""

    var body: some View {
        TerminalHost(session: session, startDirectory: startDirectory)
            .id(session.generation)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: palette, initial: true) { session.apply(palette) }
            .onChange(of: fontSize) { session.applyFont() }
            .onChange(of: fontFamily) { session.applyFont() }
            // A different shell only takes effect in a fresh session.
            .onChange(of: shell) { session.restart(in: startDirectory) }
            .overlay {
                if let exitCode = session.exitCode {
                    ContentUnavailableView {
                        Label("Shell Exited", systemImage: "terminal")
                    } description: {
                        Text(exitCode.map { "Exit code \($0)" } ?? "The process ended.")
                    } actions: {
                        Button("Restart Shell") { session.restart(in: startDirectory) }
                            .buttonStyle(.borderedProminent)
                    }
                    .background(.background)
                }
            }
    }
}

private struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    let startDirectory: URL?

    func makeNSView(context: Context) -> TerminalView {
        let view = session.start(in: startDirectory)
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: TerminalView, context: Context) {}
}
