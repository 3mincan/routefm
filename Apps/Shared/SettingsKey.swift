import SwiftUI

/// UserDefaults keys for Settings. API keys are not here: they live in the Keychain (`APIKeyStore`).
enum SettingsKey {
    // General
    static let startFolder = "general.startFolder"
    static let showsHiddenFiles = "general.showsHiddenFiles"
    static let terminalFontSize = "general.terminalFontSize"
    /// Empty: the user's login shell.
    static let terminalShell = "general.terminalShell"
    /// Font family; empty: the system monospaced font.
    static let terminalFontFamily = "general.terminalFontFamily"
    /// The Settings window's tab (`SettingsTab`), so "Add API Key…" can open the AI tab.
    static let settingsTab = "settings.tab"
    static let lastLeftDirectory = "state.lastLeftDirectory"
    static let lastRightDirectory = "state.lastRightDirectory"

    /// Comma-separated `PaneKind` raw values shown in the pane tab bar (Files is always included).
    static let enabledPaneKinds = "panes.enabledKinds"
    /// Whether a Files pane shows the Finder-style sidebar on its left.
    static let showsSidebar = "panes.showsSidebar"
    /// Paths of the folders the sidebar lists under Favourites.
    static let sidebarFavourites = "sidebar.favourites"
    /// Sidebar width in points, dragged by the handle between it and the list.
    static let sidebarWidth = "panes.sidebarWidth"

    // Appearance
    static let theme = "appearance.theme"
    static let density = "appearance.density"
    static let textSize = "appearance.textSize"
    /// Comma-separated `FileColumn` raw values the file list shows; the name column is always in it.
    static let columns = "appearance.columns"
    static let opensPreview = "appearance.opensPreview"

    // AI
    static let aiProvider = "ai.provider"
    static let aiAnthropicModel = "ai.anthropic.model"
    static let aiOpenAIModel = "ai.openAI.model"
    static let aiCustomModel = "ai.custom.model"
    static let aiCustomBaseURL = "ai.custom.baseURL"
    static let aiCustomFormat = "ai.custom.format"
    static let aiAllowsCreateFolders = "ai.allows.createFolders"
    static let aiAllowsMoveAndRename = "ai.allows.moveAndRename"
    static let aiAllowsTrash = "ai.allows.trash"
    static let aiIncludesSubfolders = "ai.includesSubfolders"
}

enum StartFolder: String, CaseIterable, Identifiable {
    case home, lastUsed
    var id: Self { self }
}

enum ListDensity: String, CaseIterable, Identifiable {
    case compact, regular
    var id: Self { self }
}

enum TextSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: Self { self }

    var pointSize: CGFloat {
        switch self {
        case .small: 11
        case .medium: 13
        case .large: 15
        }
    }
}
