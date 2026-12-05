import DeviceCore
import FileCore
import Foundation
import LinkCore
import RemoteCore
import Observation

/// App-wide state: locations the user granted access to (sandbox) and the two panes.
@MainActor
@Observable
final class AppModel {
    private(set) var locations: [BookmarkStore.Location] = []
    let leftPane = PaneModel()
    let rightPane = PaneModel()
    var activePanelIsLeft = true
    /// The Files pane whose list has keyboard focus in the key window; Finder shortcuts act on it.
    var keyFilePane: PaneModel?
    /// Shared by both panes; starts browsing the first time a Phone pane appears.
    let phone = PhoneBrowser()
    /// Saved servers for Remote panes.
    let remoteConnections = RemoteConnections()
    /// Favourites shown in the panes' sidebars, shared by both panes.
    let sidebar = SidebarModel()
    #if os(macOS)
    /// Remote items copied with ⌘C (the system pasteboard can't carry server files).
    var remoteClipboard: RemoteClipboard?
    #endif
    /// Shows the folder picker (macOS), starting in `folderPickerStart`.
    var isPickingFolder = false
    private(set) var folderPickerStart: URL?
    /// False when the picker only grants access to the folder a pane is already showing.
    private(set) var folderPickerOpensFolder = true

    private let bookmarks = BookmarkStore()
    /// Everything-style search behind "Everywhere": one background walk, then memory-only queries.
    let searchIndex = FileSearchIndex()

    #if os(iOS)
    /// Serves this phone's photos to RouteFM on a Mac signed into the same Apple Account.
    let macLink = LinkServer()
    /// The user's choice; in the background the server runs only while iOS allows (see `BackgroundTransfer`).
    private(set) var isSharingWithMac = false
    @ObservationIgnored private let backgroundTransfer = BackgroundTransfer()
    @ObservationIgnored private var isInBackground = false
    #endif

    var activePane: PaneModel { activePanelIsLeft ? leftPane : rightPane }
    var activePanel: PanelModel { activePane.files }
    var inactivePanel: PanelModel { (activePanelIsLeft ? rightPane : leftPane).files }

    init() {
        locations = bookmarks.restore()
        let defaults = UserDefaults.standard
        for pane in [leftPane, rightPane] {
            pane.files.options.showsHiddenFiles = defaults.bool(forKey: SettingsKey.showsHiddenFiles)
            pane.isPreviewVisible = defaults.bool(forKey: SettingsKey.opensPreview)
        }
        #if os(macOS)
        // Panes start in the user's home folder (or where they were); without access they offer to request it.
        let home = UserDirectories.home
        let restoresLast = defaults.string(forKey: SettingsKey.startFolder) == StartFolder.lastUsed.rawValue
        func start(_ key: String) -> URL {
            guard restoresLast, let path = defaults.string(forKey: key), FileManager.default.fileExists(atPath: path) else { return home }
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        leftPane.files.open(start(SettingsKey.lastLeftDirectory), recordHistory: false)
        rightPane.files.open(start(SettingsKey.lastRightDirectory), recordHistory: false)
        for pane in [leftPane, rightPane] { pane.files.searchIndex = searchIndex }
        rebuildSearchIndex()
        #else
        if let start = locations.first?.url {
            leftPane.files.open(start, recordHistory: false)
            rightPane.files.open(start, recordHistory: false)
        }
        #endif
    }

    func pickFolder(startingAt directory: URL? = nil, opensFolder: Bool = true) {
        folderPickerStart = directory
        folderPickerOpensFolder = opensFolder
        isPickingFolder = true
    }

    /// Called with a folder URL returned by the system picker.
    func grantAccess(to url: URL) {
        grantAccess(to: url, opensFolder: folderPickerOpensFolder)
        folderPickerOpensFolder = true
    }

    private func grantAccess(to url: URL, opensFolder: Bool) {
        bookmarks.startAccessing(url)
        do {
            try bookmarks.add(url)
        } catch {
            activePanel.open(url)
            return
        }
        locations = bookmarks.restore()
        rebuildSearchIndex()
        // Granting access to a folder a pane was waiting on reloads it in place.
        for panel in [leftPane.files, rightPane.files] where panel.needsAccess {
            panel.reload()
        }
        if opensFolder, activePanel.directory?.standardizedFileURL != url.standardizedFileURL {
            activePanel.open(url)
        }
    }

    func revokeAccess(to url: URL) {
        bookmarks.remove(url)
        locations = bookmarks.restore()
        rebuildSearchIndex()
    }

    /// Walks the home folder and every granted location once, in the background, so "Everywhere"
    /// searches read a snapshot in memory instead of walking the disk per keystroke.
    private func rebuildSearchIndex() {
        #if os(macOS)
        // Spotlight answers macOS searches, so the in-memory walk only runs when it is turned off.
        guard !SpotlightSearch.isAvailable else { return }
        let roots = Self.searchRoots(home: UserDirectories.home, locations: locations)
        // Searches read whatever the index has published so far, so this never blocks the UI.
        Task.detached(priority: .utility) { [searchIndex] in
            _ = await searchIndex.setRoots(roots)
        }
        #endif
    }

    #if os(macOS)
    /// Home plus the granted folders; a folder already inside another root is left out.
    private static func searchRoots(home: URL, locations: [BookmarkStore.Location]) -> [URL] {
        var roots = [home.standardizedFileURL]
        for location in locations {
            let url = location.url.standardizedFileURL
            guard !roots.contains(where: { url.path == $0.path || url.path.hasPrefix($0.path + "/") }) else { continue }
            roots.append(url)
        }
        return roots
    }
    #endif

    func toggleActivePanel() {
        activePanelIsLeft.toggle()
    }

    #if os(iOS)
    /// Turns wireless Mac access on or off; returns a message explaining why it could not start.
    func setSharingWithMac(_ enabled: Bool, deviceName: String) async -> String? {
        isSharingWithMac = false
        macLink.stop()
        guard enabled else { return nil }
        guard await PhotoLibrary.requestAccess() else {
            return "Allow RouteFM to access your photos in Settings to share them with your Mac."
        }
        guard let secret = LinkPairing.secret(createIfMissing: false) else {
            return "Open RouteFM on a Mac signed into the same Apple Account first, then try again. Without iCloud, connect the iPhone with a cable."
        }
        do {
            macLink.onTransferChange = { [weak self] in self?.backgroundTransfer.update($0) }
            backgroundTransfer.onBackgroundWorkEnded = { [weak self] in
                guard let self, self.isInBackground else { return }
                self.macLink.stop()
            }
            try macLink.start(secret: secret, deviceName: deviceName, library: PhotoLibrary())
            isSharingWithMac = true
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Screen locked / app left: keep a running copy alive as a background task; otherwise serve for
    /// the short grace period iOS gives, then stop (keeping the user's choice for when the app returns).
    func pauseSharingWithMac() {
        isInBackground = true
        guard isSharingWithMac, macLink.state != .stopped, !backgroundTransfer.isActive else { return }
        if macLink.isConnected {
            backgroundTransfer.beginGracePeriod()
        } else {
            macLink.stop()
        }
    }

    func resumeSharingWithMac(deviceName: String) async {
        isInBackground = false
        backgroundTransfer.endGracePeriod()
        guard isSharingWithMac, macLink.state == .stopped else { return }
        _ = await setSharingWithMac(true, deviceName: deviceName)
    }
    #endif
}
