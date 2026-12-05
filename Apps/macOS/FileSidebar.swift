import AppKit
import FileCore
import SwiftUI

/// Finder-style shortcuts at the left of a pane: Recents, Favourites, iCloud Drive, Shared and Locations.
/// It only navigates; every row opens a folder in this pane.
struct FileSidebar: View {
    @Environment(AppModel.self) private var model
    @Bindable var pane: PaneModel

    private var panel: PanelModel { pane.files }
    private var sidebar: SidebarModel { model.sidebar }

    private var iCloudDrive: URL? {
        let url = UserDirectories.home.appending(
            path: "Library/Mobile Documents/com~apple~CloudDocs",
            directoryHint: .isDirectory
        )
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    private var volumes: [URL] {
        let volumes = URL(filePath: "/Volumes", directoryHint: .isDirectory)
        let contents = try? FileManager.default.contentsOfDirectory(
            at: volumes,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return (contents ?? []).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    var body: some View {
        List {
            Section("Favourites") {
                Button { panel.showRecents() } label: {
                    row(Text("Recents"), systemImage: "clock", isCurrent: pane.kind == .files && panel.isShowingRecents)
                }
                ForEach(sidebar.favourites, id: \.self) { url in
                    Button { open(url) } label: {
                        row(Text(url.lastPathComponent), systemImage: "folder", isCurrent: isCurrent(url))
                    }
                    .contextMenu {
                        Button("Remove from Favourites") { sidebar.remove(url) }
                    }
                }
                if let directory = panel.directory, !sidebar.contains(directory) {
                    Button { sidebar.add(directory) } label: {
                        row(Text("Add to Favourites"), systemImage: "plus.circle", isCurrent: false)
                    }
                }
            }
            if let iCloudDrive {
                Section {
                    Button { open(iCloudDrive) } label: {
                        row(Text("iCloud Drive"), systemImage: "icloud", isCurrent: isCurrent(iCloudDrive))
                    }
                }
            }
            Section("Shared") {
                let shared = URL(filePath: "/Users/Shared", directoryHint: .isDirectory)
                Button { open(shared) } label: {
                    row(Text("Shared"), systemImage: "person.2", isCurrent: isCurrent(shared))
                }
            }
            Section("Locations") {
                ForEach(model.locations) { location in
                    Button { open(location.url) } label: {
                        row(Text(location.url.lastPathComponent), systemImage: "externaldrive", isCurrent: isCurrent(location.url))
                    }
                }
                ForEach(volumes, id: \.self) { volume in
                    Button { open(volume) } label: {
                        row(Text(volume.lastPathComponent), systemImage: "internaldrive", isCurrent: isCurrent(volume))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Sidebar"))
    }

    /// One shortcut; the one the pane is showing is filled with the accent colour.
    private func row(_ title: Text, systemImage: String, isCurrent: Bool) -> some View {
        Label {
            title.lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        }
        .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isCurrent ? Color.accentColor : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// The pane is listing `url` itself (not search or AI results drawn from elsewhere).
    private func isCurrent(_ url: URL) -> Bool {
        guard pane.kind == .files, !panel.isShowingResults, let directory = panel.directory else { return false }
        return directory.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/")
            == url.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/")
    }

    private func open(_ url: URL) {
        pane.kind = .files
        panel.open(url)
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        count > 1 && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}

/// The divider between the sidebar and the list: drag to resize, double-click to restore the default.
struct SidebarResizeHandle: View {
    @Binding var width: CGFloat
    var range: ClosedRange<CGFloat> = PaneModel.sidebarWidthRange
    var defaultWidth: CGFloat = PaneModel.defaultSidebarWidth
    @State private var dragStart: CGFloat?
    @State private var isHovering = false

    var body: some View {
        // A 1pt line, so no band of empty space sits between the sidebar and the list; the grab area is
        // an invisible overlay that reaches a few points into both sides instead of taking layout space.
        Divider()
            .overlay {
                Color.clear
                    .frame(width: 11)
                    .contentShape(.rect)
                    .onHover { hovering in
                        isHovering = hovering
                        if hovering {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = dragStart ?? width
                                dragStart = start
                                width = clamp(start + value.translation.width)
                            }
                            .onEnded { _ in dragStart = nil }
                    )
                    .onTapGesture(count: 2) { width = defaultWidth }
            }
            .accessibilityElement()
        .accessibilityLabel(Text("Sidebar"))
        .accessibilityValue("\(Int(width))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: width = clamp(width + 20)
            case .decrement: width = clamp(width - 20)
            @unknown default: break
            }
        }
    }

    private func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
