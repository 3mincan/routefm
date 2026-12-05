import FileCore
import Foundation
import Observation

/// Finder-style sidebar shortcuts. Favourites start with the folders every account has and the user can
/// add the folder a pane is showing; the choice is remembered between launches.
@MainActor
@Observable
final class SidebarModel {
    private(set) var favourites: [URL]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let paths = defaults.stringArray(forKey: SettingsKey.sidebarFavourites) {
            favourites = paths.map { URL(filePath: $0, directoryHint: .isDirectory) }
        } else {
            favourites = Self.standardFavourites()
        }
    }

    func contains(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return favourites.contains { $0.standardizedFileURL.path == path }
    }

    func add(_ url: URL) {
        guard !contains(url) else { return }
        favourites.append(url)
        save()
    }

    func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        favourites.removeAll { $0.standardizedFileURL.path == path }
        save()
    }

    private func save() {
        defaults.set(favourites.map { $0.path(percentEncoded: false) }, forKey: SettingsKey.sidebarFavourites)
    }

    /// Home, Desktop, Documents, Downloads and Applications, skipping what this account does not have.
    static func standardFavourites(home: URL = UserDirectories.home) -> [URL] {
        var folders = [home]
        for name in ["Desktop", "Documents", "Downloads"] {
            folders.append(home.appending(path: name, directoryHint: .isDirectory))
        }
        folders.append(URL(filePath: "/Applications", directoryHint: .isDirectory))
        return folders.filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }
}
