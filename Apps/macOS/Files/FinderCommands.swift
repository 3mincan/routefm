import AppKit
import FileCore
import SwiftUI

/// Finder's keyboard shortcuts for the Files pane whose list has keyboard focus. Without that focus
/// (typing in a text field, a sheet or Settings is in front) the items are disabled, so ⌘⌫, Return and
/// Space go to whatever is focused, and Copy/Paste do their usual text editing.
struct FinderCommands: Commands {
    let model: AppModel

    private var target: (any FinderCommandTarget)? {
        guard let pane = model.keyFilePane else { return nil }
        let otherPane = pane === model.leftPane ? model.rightPane : model.leftPane
        if pane.kind == .remote, let remote = pane.remote {
            return RemoteCommandTarget(pane: pane, remote: remote, otherPane: otherPane, model: model)
        }
        guard pane.kind == .files else { return nil }
        return FileCommandTarget(pane: pane, undoManager: NSApp.keyWindow?.undoManager, remoteClipboard: model.remoteClipboard)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Folder") { target?.newFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(target?.canCreateItems != true)
            Divider()
            Button("Open") { target?.open() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(target?.hasSelection != true)
            Button("Open Folder…") { model.pickFolder(startingAt: model.activePanel.directory) }
                .keyboardShortcut("o", modifiers: [.command, .option])
            Divider()
            Button("Rename") { target?.beginRename() }
                .keyboardShortcut(.return, modifiers: [])
                .disabled(target?.hasSelection != true)
            Button("Duplicate") { target?.duplicate() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(target?.canDuplicate != true)
            Button(target?.deleteTitle ?? String(localized: "Move to Trash")) { target?.delete() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(target?.hasSelection != true)
        }

        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { send(#selector(NSText.cut(_:))) }
                .keyboardShortcut("x", modifiers: .command)
                .disabled(target != nil)
            Button("Copy") {
                if let target { target.copyToPasteboard() } else { send(#selector(NSText.copy(_:))) }
            }
            .keyboardShortcut("c", modifiers: .command)
            Button("Paste") {
                if let target { target.paste(moving: false) } else { send(#selector(NSText.paste(_:))) }
            }
            .keyboardShortcut("v", modifiers: .command)
            Button("Move Item Here") { target?.paste(moving: true) }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(target?.canMoveHere != true)
            Button("Select All") { send(#selector(NSResponder.selectAll(_:))) }
                .keyboardShortcut("a", modifiers: .command)
        }

        CommandGroup(before: .sidebar) {
            Button("Find…") { target?.find() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(target?.isLocal != true)
            Divider()
            Button("Show or Hide Hidden Files") { target?.toggleHiddenFiles() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(target == nil)
            Button("Quick Look") { target?.togglePreview() }
                .keyboardShortcut(" ", modifiers: [])
                .disabled(target?.isLocal != true)
            Divider()
        }

        CommandMenu("Go") {
            Button("Back") { target?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(target == nil)
            Button("Forward") { target?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(target?.isLocal != true)
            Button("Enclosing Folder") { target?.goUp() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(target == nil)
            Button("Open Selection") { target?.open() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(target?.hasSelection != true)
            Divider()
            ForEach(GoLocation.allCases) { location in
                Button(location.title) { target?.go(to: location.url) }
                    .keyboardShortcut(location.shortcut, modifiers: location.modifiers)
                    .disabled(target?.isLocal != true)
            }
            Divider()
            Button("Go to Folder…") { target?.goToFolder() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(target?.isLocal != true)
        }
    }
}

/// Finder's Go menu locations (inside the real home folder, not the app container).
enum GoLocation: CaseIterable, Identifiable {
    case home, desktop, documents, downloads, applications

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .desktop: "Desktop"
        case .documents: "Documents"
        case .downloads: "Downloads"
        case .applications: "Applications"
        }
    }

    var url: URL {
        let home = UserDirectories.home
        return switch self {
        case .home: home
        case .desktop: home.appending(path: "Desktop", directoryHint: .isDirectory)
        case .documents: home.appending(path: "Documents", directoryHint: .isDirectory)
        case .downloads: home.appending(path: "Downloads", directoryHint: .isDirectory)
        case .applications: URL(filePath: "/Applications", directoryHint: .isDirectory)
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .home: "h"
        case .desktop: "d"
        case .documents: "o"
        case .downloads: "l"
        case .applications: "a"
        }
    }

    var modifiers: EventModifiers {
        self == .downloads ? [.command, .option] : [.command, .shift]
    }
}

extension FinderCommands {
    /// Standard edit actions for text fields and other views when no file list is focused.
    private func send(_ action: Selector) {
        NSApp.sendAction(action, to: nil, from: nil)
    }
}
