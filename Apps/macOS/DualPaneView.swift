import FileCore
import SwiftUI

/// The main window: two equal panes, each able to show files, a terminal, a phone or a remote server.
struct DualPaneView: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("paneSplit") private var paneSplit = 0.5
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        @Bindable var model = model
        ResizableSplit(fraction: $paneSplit, minLeading: 320, minTrailing: 320) {
            PaneView(pane: model.leftPane, otherPane: model.rightPane, isActive: model.activePanelIsLeft)
                .simultaneousGesture(TapGesture().onEnded { model.activePanelIsLeft = true })
        } trailing: {
            PaneView(pane: model.rightPane, otherPane: model.leftPane, isActive: !model.activePanelIsLeft)
                .simultaneousGesture(TapGesture().onEnded { model.activePanelIsLeft = false })
        }
        .fileImporter(isPresented: $model.isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                model.grantAccess(to: url)
            }
        }
        .fileDialogDefaultDirectory(model.folderPickerStart)
        .onChange(of: model.leftPane.files.directory) { _, directory in
            UserDefaults.standard.set(directory?.path(percentEncoded: false), forKey: SettingsKey.lastLeftDirectory)
        }
        .onChange(of: model.rightPane.files.directory) { _, directory in
            UserDefaults.standard.set(directory?.path(percentEncoded: false), forKey: SettingsKey.lastRightDirectory)
        }
        .fileDialogConfirmationLabel(model.folderPickerOpensFolder ? "Open" : "Allow Access")
        .onChange(of: model.phone.transfer != nil) { _, isCopying in
            if isCopying {
                openWindow(id: PhoneTransferWindow.id)
            } else {
                dismissWindow(id: PhoneTransferWindow.id)
            }
        }
    }
}

struct PaneView: View {
    @Bindable var pane: PaneModel
    /// Destination for copies (e.g. photos from the phone).
    let otherPane: PaneModel
    let isActive: Bool
    /// Owned here (not in `PaneModel`) because it holds AppKit views; survives switching pane kinds.
    @State private var terminal = TerminalSession()
    @AppStorage(SettingsKey.enabledPaneKinds) private var enabledKinds = ""


    var body: some View {
        VStack(spacing: 0) {
            PaneKindBar(kinds: PaneKind.enabled(enabledKinds), selection: $pane.kind, isActive: isActive, isAIVisible: $pane.isAICommandVisible)

            Divider()

            switch pane.kind {
            case .files:
                FilePaneView(pane: pane)
            case .terminal:
                TerminalPaneView(session: terminal, startDirectory: pane.files.directory)
                if pane.isAICommandVisible {
                    Divider()
                    AICommandBar(pane: pane, usesSelection: false)
                }
            case .phone:
                PhonePaneView(
                    pane: pane,
                    destination: otherPane.files,
                    filesToSend: otherPane.kind == .files ? otherPane.files.selectedURLs : []
                )
            case .remote:
                RemotePaneView(pane: pane, otherPane: otherPane)
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: enabledKinds, initial: true) {
            // A kind turned off in Settings falls back to Files.
            if !PaneKind.enabled(enabledKinds).contains(pane.kind) { pane.kind = .files }
        }
    }
}

/// Full-width tab bar choosing what a pane shows; tinted while the pane is active.
private struct PaneKindBar: View {
    @Environment(\.themePalette) private var palette
    let kinds: [PaneKind]
    @Binding var selection: PaneKind
    let isActive: Bool
    @Binding var isAIVisible: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(kinds) { kind in
                let isSelected = kind == selection
                Button {
                    selection = kind
                } label: {
                    Label(kind.title, systemImage: kind.systemImage)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .fontWeight(isSelected ? .semibold : .regular)
                .background(isSelected ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                .help("Show \(kind.title) (⌘\((kinds.firstIndex(of: kind) ?? 0) + 1))")
            }
            Toggle("Ask AI", systemImage: "sparkles", isOn: $isAIVisible)
                .toggleStyle(.button)
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 6)
                .help("Ask AI (⌘K)")
        }
        .padding(4)
        .background(isActive ? AnyShapeStyle(.tint.opacity(0.08)) : AnyShapeStyle(.clear))
        .background(palette?.chrome.color ?? .clear)
    }
}
