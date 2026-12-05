import AppKit
import FileCore
import RemoteCore
import SwiftUI

/// Browsing a connected server: the native list, copying to and from the other pane, and the AI bar.
struct RemoteBrowserView: View {
    @Environment(AppModel.self) private var model
    @Bindable var pane: PaneModel
    @Bindable var remote: RemotePanelModel
    let otherPane: PaneModel
    @AppStorage(SettingsKey.density) private var density = ListDensity.regular
    @AppStorage(SettingsKey.textSize) private var textSize = TextSize.medium

    private var commands: RemoteCommandTarget { RemoteCommandTarget(pane: pane, remote: remote, otherPane: otherPane, model: model) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            FileTableView(model: remote, actions: actions, visibleColumns: [.name, .size, .modified],
                          rowHeight: density == .compact ? 18 : 24, fontSize: textSize.pointSize)
                .overlay {
                    if let error = remote.error {
                        ContentUnavailableView("Cannot Open Folder", systemImage: "exclamationmark.triangle", description: Text(error))
                    } else if remote.isLoading, remote.items.isEmpty {
                        ProgressView()
                    }
                }
                .overlay(alignment: .bottom) {
                    if let transfer = remote.transfer {
                        HStack {
                            ProgressView(value: Double(transfer.done), total: Double(max(transfer.total, 1)))
                                .frame(width: 120)
                            Text("\(transfer.title) \(transfer.done)/\(transfer.total)").monospacedDigit()
                            Button("Stop", systemImage: "stop.circle", action: remote.cancelTransfer)
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                        }
                        .padding(8)
                        .background(.regularMaterial, in: .rect(cornerRadius: 8))
                        .padding()
                    }
                }
            if pane.isAICommandVisible {
                Divider()
                RemoteAICommandBar(pane: pane, remote: remote)
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { remote.failure != nil }, set: { if !$0 { remote.failure = nil } })) {
        } message: {
            Text(remote.failure ?? "")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button("Disconnect", systemImage: "eject") {
                remote.disconnect()
                pane.remote = nil
            }
            .help("Disconnect from \(remote.connection.name)")
            Button("Back", systemImage: "chevron.left", action: remote.goBack)
                .disabled(!remote.canGoBack)
                .help("Back (⌘[)")
            Button("Up", systemImage: "arrow.up", action: remote.goUp)
                .disabled(!remote.canGoUp)
                .help("Enclosing Folder (⌘↑)")
            Text("\(remote.connection.name): \(remote.displayPath)")
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Reload", systemImage: "arrow.clockwise") { remote.reload() }
                .help("Reload")
            Button("New Folder", systemImage: "folder.badge.plus", action: remote.newFolder)
                .help("New Folder (⇧⌘N)")
            Button("Download", systemImage: "arrow.down.circle") { commands.downloadToOtherPane() }
                .disabled(remote.selection.isEmpty || commands.localFolder == nil || remote.transfer != nil)
                .help(commands.localFolder.map { "Download selected items to “\($0.lastPathComponent)”" } ?? "Open a folder in the other pane to download into")
            Button("Upload", systemImage: "arrow.up.circle") { remote.upload(commands.localSelection) }
                .disabled(commands.localSelection.isEmpty || remote.transfer != nil)
                .help("Upload the items selected in the other pane here")
            Toggle("Hidden Files", systemImage: "eye", isOn: $remote.options.showsHiddenFiles)
                .help("Show Hidden Files (⇧⌘.)")
        }
        .paneToolbarStyle()
    }

    private var actions: FileTableActions {
        let commands = commands
        return FileTableActions(
            open: remote.openSelection,
            rename: { id, name in remote.rename(id, to: name) },
            buildMenu: { [remote, pane] menu in
                let selected = remote.selectedRemoteItems
                if !selected.isEmpty {
                    menu.addItem(String(localized: "Open"), symbol: "arrow.up.forward.app", action: remote.openSelection)
                    if let folder = commands.localFolder {
                        menu.addItem(String(localized: "Download to “\(folder.lastPathComponent)”"), symbol: "arrow.down.circle", action: commands.downloadToOtherPane)
                    }
                    menu.addItem(.separator())
                    menu.addItem(String(localized: "Rename"), symbol: "pencil", enabled: selected.count == 1, action: remote.beginRename)
                    menu.addItem(String(localized: "Copy"), symbol: "doc.on.doc", action: commands.copyToPasteboard)
                    menu.addItem(String(localized: "Delete…"), symbol: "trash", action: remote.confirmDelete)
                    menu.addItem(.separator())
                }
                menu.addItem(String(localized: "New Folder"), symbol: "folder.badge.plus", action: remote.newFolder)
                if commands.canPaste {
                    menu.addItem(String(localized: "Paste"), symbol: "doc.on.clipboard") { commands.paste(moving: false) }
                }
                if !commands.localSelection.isEmpty {
                    menu.addItem(String(localized: "Upload \(commands.localSelection.count) Items Here"), symbol: "arrow.up.circle") {
                        remote.upload(commands.localSelection)
                    }
                }
                menu.addItem(String(localized: "Ask AI…"), symbol: "sparkles") { pane.isAICommandVisible = true }
                if selected.count == 1, let item = selected.first {
                    menu.addItem(.separator())
                    menu.addItem(String(localized: "Copy Path"), symbol: "link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.path, forType: .string)
                    }
                }
            },
            keyFocusChanged: { [model, pane] focused in
                if focused {
                    model.keyFilePane = pane
                    model.activePanelIsLeft = pane === model.leftPane
                } else if model.keyFilePane === pane {
                    model.keyFilePane = nil
                }
            },
            pasteboardWriter: remote.pasteboardWriter(for:),
            dropTypes: FileDrag.remoteDropTypes,
            validateDrop: { [model, remote] info, folder in
                guard remote.transfer == nil else { return [] }
                let target = folder.flatMap { remote.remoteItem(for: $0.id)?.path }
                if let (source, items) = model.remoteItems(for: FileDrag.remoteURLs(info)) {
                    guard source === remote else { return .copy }
                    // Within one server: only onto a folder row, and only somewhere new.
                    guard let target, items.contains(where: { RemotePath.parent(of: $0.path) != target }) else { return [] }
                    return .move
                }
                return FileDrag.fileURLs(info).isEmpty ? [] : .copy
            },
            acceptDrop: { [model, remote] info, folder in
                let target = folder.flatMap { remote.remoteItem(for: $0.id)?.path }
                if let (source, items) = model.remoteItems(for: FileDrag.remoteURLs(info)) {
                    if source === remote {
                        guard let target else { return false }
                        remote.move(items, into: target)
                    } else {
                        remote.copy(items, from: source, into: target)
                    }
                    return true
                }
                let urls = FileDrag.fileURLs(info)
                guard !urls.isEmpty else { return false }
                remote.upload(urls, into: target)
                return true
            }
        )
    }
}
