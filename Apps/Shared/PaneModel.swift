import Foundation
import Observation

/// What a pane of the dual-pane window is showing.
enum PaneKind: String, CaseIterable, Identifiable {
    case files
    case terminal
    case phone
    case remote

    var id: Self { self }

    var title: String {
        switch self {
        case .files: String(localized: "Files")
        case .terminal: String(localized: "Terminal")
        case .phone: String(localized: "Phone")
        case .remote: String(localized: "Remote")
        }
    }

    /// Kinds shown in the tab bar, in order; Files cannot be turned off.
    static func enabled(_ stored: String) -> [PaneKind] {
        guard !stored.isEmpty else { return allCases }
        let names = Set(stored.split(separator: ",").map(String.init))
        return allCases.filter { $0 == .files || names.contains($0.rawValue) }
    }

    static func storing(_ kinds: Set<PaneKind>) -> String {
        allCases.filter { $0 == .files || kinds.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    var systemImage: String {
        switch self {
        case .files: "folder"
        case .terminal: "terminal"
        case .phone: "iphone"
        case .remote: "network"
        }
    }
}

/// One side of the window. Keeps its file panel alive while another kind is shown,
/// so switching back restores the folder (and the terminal starts there).
@MainActor
@Observable
final class PaneModel {
    var kind: PaneKind
    let files = PanelModel()
    var isPreviewVisible = false
    /// The AI command bar at the bottom of a Files pane.
    var isAICommandVisible = false
    /// Go ▸ Go to Folder… (⇧⌘G) sheet.
    var isGoingToFolder = false
    /// The app whose Uninstall… sheet is open (macOS).
    var uninstallingApp: URL?
    /// Find ▸ Find… (⌘F) shows the search field above the file list.
    var isSearchVisible = false
    /// Finder-style shortcuts on the pane's left side; remembered between launches.
    var isSidebarVisible: Bool {
        didSet { UserDefaults.standard.set(isSidebarVisible, forKey: SettingsKey.showsSidebar) }
    }
    /// Width of the sidebar in points, dragged by its handle; remembered between launches.
    var sidebarWidth: CGFloat {
        didSet { UserDefaults.standard.set(Double(sidebarWidth), forKey: SettingsKey.sidebarWidth) }
    }

    static let defaultSidebarWidth: CGFloat = 190
    /// Narrow enough to stay readable, wide enough to leave the list room.
    static let sidebarWidthRange: ClosedRange<CGFloat> = 140...340
    /// The server this pane is browsing in Remote mode.
    var remote: RemotePanelModel?
    /// Share of the pane's width given to the list while the preview is open.
    var previewSplit = PaneModel.defaultPreviewSplit

    static let defaultPreviewSplit = 0.62

    init(kind: PaneKind = .files) {
        self.kind = kind
        // Shown until the user closes it, like Finder's sidebar.
        isSidebarVisible = UserDefaults.standard.object(forKey: SettingsKey.showsSidebar) as? Bool ?? true
        let storedWidth = UserDefaults.standard.object(forKey: SettingsKey.sidebarWidth) as? Double
        let width = CGFloat(storedWidth ?? Double(Self.defaultSidebarWidth))
        sidebarWidth = min(max(width, Self.sidebarWidthRange.lowerBound), Self.sidebarWidthRange.upperBound)
    }
}
