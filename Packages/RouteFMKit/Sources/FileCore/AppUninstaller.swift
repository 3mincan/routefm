#if os(macOS)
import CoreServices
import Foundation
import Security

/// What an app bundle says about itself: the identifiers its leftovers are named after.
public struct AppBundleInfo: Sendable, Hashable {
    public let url: URL
    public let name: String
    public let bundleIdentifier: String?
    public let version: String?
    /// Identifiers of the helpers, login items, XPC services and extensions inside the bundle.
    public let embeddedIdentifiers: Set<String>
    /// App groups from the signature; their containers are named after them.
    public let applicationGroups: Set<String>

    public init(
        url: URL,
        name: String,
        bundleIdentifier: String?,
        version: String? = nil,
        embeddedIdentifiers: Set<String> = [],
        applicationGroups: Set<String> = []
    ) {
        self.url = url
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.embeddedIdentifiers = embeddedIdentifiers
        self.applicationGroups = applicationGroups
    }

    /// Reads the bundle's Info.plist, its embedded bundles and its signature.
    public init?(appURL url: URL) {
        guard let bundle = Bundle(url: url) else { return nil }
        self.init(
            url: url,
            // The name in Finder; caches and support folders are usually named after it.
            name: url.deletingPathExtension().lastPathComponent,
            bundleIdentifier: bundle.bundleIdentifier,
            version: bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
            embeddedIdentifiers: Self.embeddedIdentifiers(in: url, vendorOf: bundle.bundleIdentifier),
            applicationGroups: Self.applicationGroups(of: url)
        )
    }

    /// Apps that come with macOS: never offered for removal.
    public var isApple: Bool {
        bundleIdentifier?.hasPrefix("com.apple.") == true
            || url.standardizedFileURL.path(percentEncoded: false).hasPrefix("/System/")
    }

    private static let embeddedFolders = [
        "Contents/Library/LoginItems", "Contents/Library/LaunchServices", "Contents/Helpers",
        "Contents/XPCServices", "Contents/PlugIns",
    ]

    /// Only identifiers of the app's own maker count: a bundled third-party component (an updater,
    /// a crash reporter) names files many apps share.
    private static func embeddedIdentifiers(in app: URL, vendorOf identifier: String?) -> Set<String> {
        guard let identifier else { return [] }
        let vendor = identifier.split(separator: ".").prefix(2).joined(separator: ".") + "."
        var identifiers: Set<String> = []
        for folder in embeddedFolders {
            let contents = (try? FileManager.default.contentsOfDirectory(at: app.appending(path: folder), includingPropertiesForKeys: nil)) ?? []
            for child in contents where ["app", "xpc", "appex"].contains(child.pathExtension) || folder.hasSuffix("LaunchServices") {
                if let embedded = Bundle(url: child)?.bundleIdentifier { identifiers.insert(embedded) }
                else if folder.hasSuffix("LaunchServices") { identifiers.insert(child.lastPathComponent) }
            }
        }
        return identifiers.filter { $0.hasPrefix(vendor) }
    }

    static func applicationGroups(of app: URL) -> Set<String> {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return [] }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let entitlements = dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return [] }
        return Set(entitlements["com.apple.security.application-groups"] as? [String] ?? [])
    }
}

/// A file or folder an app left outside its bundle.
public struct AppLeftover: Identifiable, Sendable, Hashable {
    public enum Reason: Sendable, Hashable {
        /// Named after the app's bundle identifier, or one of the identifiers it embeds.
        case bundleIdentifier(String)
        /// Named after one of the app's application groups.
        case applicationGroup(String)
        /// A launch job that runs a program inside the app.
        case launchJob
        /// Named after the app alone; less certain, so only selected when nothing else claims it.
        case appName
    }

    public var id: URL { url }
    public let url: URL
    public let reason: Reason
    /// Bytes moving it to the Trash frees; `nil` when it could not be measured.
    public var size: Int64?
    /// Selected for the user. A group not named after the app may serve other apps of its maker.
    public var isSuggested = true

    /// Matches by identifier are certain; a name can belong to something else.
    public var isCertain: Bool {
        if case .appName = reason { return false }
        return true
    }
}

/// Everything an uninstall would move to the Trash, found before anything moves.
public struct AppUninstallReport: Sendable {
    public let app: AppBundleInfo
    public let appSize: Int64?
    public let lastUsed: Date?
    public let leftovers: [AppLeftover]
}

/// Finds what an app keeps outside its bundle (AppCleaner-style): support files, caches, preferences,
/// containers, saved state, logs and launch jobs in the user's and the computer's Library.
public struct AppUninstallScanner: Sendable {
    /// Where to look. Tests pass temporary folders.
    public let libraries: [URL]
    /// Other installed apps; a file one of them claims more precisely is theirs.
    public let otherApps: [AppBundleInfo]

    public init(libraries: [URL] = AppUninstallScanner.defaultLibraries, otherApps: [AppBundleInfo] = []) {
        self.libraries = libraries
        self.otherApps = otherApps
    }

    public static var defaultLibraries: [URL] {
        [UserDirectories.home.appending(path: "Library", directoryHint: .isDirectory),
         URL(filePath: "/Library", directoryHint: .isDirectory)]
    }

    /// Folders inside a Library that hold one entry per app.
    static let searchFolders = [
        "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers", "Group Containers",
        "Saved Application State", "HTTPStorages", "WebKit", "Cookies", "Logs", "Logs/DiagnosticReports",
        "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools", "Application Scripts",
    ]
    /// Where a folder named after the app alone is likely the app's own.
    static let nameMatchFolders: Set<String> = ["Application Support", "Caches", "Logs"]

    public func scan(_ app: AppBundleInfo) async -> AppUninstallReport {
        await Task.detached(priority: .userInitiated) {
            let leftovers = findLeftovers(of: app).map { leftover in
                var measured = leftover
                measured.size = Self.allocatedSize(of: leftover.url)
                return measured
            }
            return AppUninstallReport(
                app: app,
                appSize: Self.allocatedSize(of: app.url),
                lastUsed: Self.lastUsedDate(of: app.url),
                leftovers: leftovers.sorted { $0.url.path < $1.url.path }
            )
        }.value
    }

    /// The matching itself, without measuring; synchronous so tests can call it directly.
    public func findLeftovers(of app: AppBundleInfo) -> [AppLeftover] {
        var identifiers = app.embeddedIdentifiers
        if let id = app.bundleIdentifier { identifiers.insert(id) }
        guard !identifiers.isEmpty || !app.name.isEmpty else { return [] }
        let names = Set([app.name, app.name.replacingOccurrences(of: " ", with: "")].map { $0.lowercased() }).filter { $0.count >= 3 }
        let otherNames = Set(otherApps.map { $0.name.lowercased() })
        var found: [URL: AppLeftover] = [:]

        for library in libraries {
            for folder in Self.searchFolders {
                let directory = library.appending(path: folder, directoryHint: .isDirectory)
                guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { continue }
                for entry in entries {
                    if Self.nameMatchFolders.contains(folder), let vendor = Self.vendorName(of: app.bundleIdentifier),
                       entry.lastPathComponent.lowercased() == vendor {
                        for child in Self.vendorFolderMatches(in: entry, app: app, vendor: vendor) where found[child] == nil {
                            found[child] = AppLeftover(url: child, reason: .appName, size: nil)
                        }
                        continue
                    }
                    let reason = match(entry, in: folder, identifiers: identifiers, groups: app.applicationGroups, names: names, otherNames: otherNames, app: app)
                    if let reason, found[entry] == nil {
                        var leftover = AppLeftover(url: entry, reason: reason, size: nil)
                        if case .applicationGroup(let group) = reason, let id = app.bundleIdentifier {
                            leftover.isSuggested = group.contains(id)
                        }
                        found[entry] = leftover
                    }
                }
            }
        }
        return Array(found.values)
    }

    private func match(
        _ entry: URL,
        in folder: String,
        identifiers: Set<String>,
        groups: Set<String>,
        names: Set<String>,
        otherNames: Set<String>,
        app: AppBundleInfo
    ) -> AppLeftover.Reason? {
        let fileName = entry.lastPathComponent
        let base = Self.stripKnownExtensions(fileName)

        if folder == "Group Containers", groups.contains(fileName) {
            // A maker's shared group (Microsoft's sign-in, for one) stays while another of its apps uses it.
            if otherApps.contains(where: { $0.applicationGroups.contains(fileName) }) { return nil }
            return .applicationGroup(fileName)
        }
        if folder == "LaunchAgents" || folder == "LaunchDaemons", Self.launchJob(entry, runsInside: app.url) {
            return .launchJob
        }
        // Group containers are "TEAMID.identifier" or "group.identifier".
        var candidates = [base]
        if folder == "Group Containers", let dot = base.firstIndex(of: ".") {
            candidates.append(String(base[base.index(after: dot)...]))
        }
        if folder == "Logs/DiagnosticReports" {
            // Crash reports are named "Executable-2026-11-01-…ips" or "Executable_…".
            let lowered = base.lowercased()
            if names.contains(where: { lowered.hasPrefix($0 + "-") || lowered.hasPrefix($0 + "_") }) { return .appName }
            return nil
        }
        for candidate in candidates {
            for identifier in identifiers where candidate == identifier || candidate.hasPrefix(identifier + ".") {
                if claimedByAnotherApp(candidate, moreSpecificThan: identifier) { return nil }
                return .bundleIdentifier(identifier)
            }
        }
        if Self.nameMatchFolders.contains(folder), names.contains(base.lowercased()), !otherNames.contains(base.lowercased()) {
            return .appName
        }
        return nil
    }

    /// "com.vendor.App.Beta" belongs to the Beta when both are installed, not to "com.vendor.App".
    private func claimedByAnotherApp(_ candidate: String, moreSpecificThan identifier: String) -> Bool {
        otherApps.contains { other in
            guard let otherID = other.bundleIdentifier, otherID.count > identifier.count else { return false }
            return candidate == otherID || candidate.hasPrefix(otherID + ".")
        }
    }

    /// "google" for "com.google.Chrome": makers keep "Application Support/Google/Chrome".
    static func vendorName(of identifier: String?) -> String? {
        let parts = identifier?.lowercased().split(separator: ".") ?? []
        guard parts.count >= 3, parts[1].count >= 3 else { return nil }
        return String(parts[1])
    }

    /// In the maker's folder, the subfolder named after the app ("Google Chrome" or just "Chrome").
    static func vendorFolderMatches(in folder: URL, app: AppBundleInfo, vendor: String) -> [URL] {
        let full = app.name.lowercased()
        var short = full
        if short.hasPrefix(vendor + " ") { short.removeFirst(vendor.count + 1) }
        let wanted = Set([full, short, full.replacingOccurrences(of: " ", with: "")]).filter { $0.count >= 3 }
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return children.filter { wanted.contains($0.lastPathComponent.lowercased()) }
    }

    static func stripKnownExtensions(_ name: String) -> String {
        var base = name
        for suffix in [".plist", ".savedState", ".binarycookies", ".log"] where base.hasSuffix(suffix) {
            base.removeLast(suffix.count)
        }
        return base
    }

    /// A launch job whose program lives inside the app, whatever its file is called.
    static func launchJob(_ plist: URL, runsInside app: URL) -> Bool {
        guard plist.pathExtension == "plist",
              let data = try? Data(contentsOf: plist),
              let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        let program = (job["Program"] as? String) ?? (job["ProgramArguments"] as? [String])?.first
        guard let program else { return false }
        let appPath = app.standardizedFileURL.path(percentEncoded: false)
        let prefix = appPath.hasSuffix("/") ? appPath : appPath + "/"
        return program.hasPrefix(prefix)
    }

    /// What moving the item frees on disk; `nil` when it can't be read.
    public static func allocatedSize(of url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        guard values.isDirectory == true else {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        // macOS withholds some folders (another app's container): an unknown size, never a wrong one.
        final class Failure: @unchecked Sendable { var occurred = false }
        let failure = Failure()
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [],
            errorHandler: { _, _ in failure.occurred = true; return true }
        ) else { return nil }
        var total: Int64 = 0
        for case let child as URL in enumerator {
            guard let values = try? child.resourceValues(forKeys: keys) else { failure.occurred = true; continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return failure.occurred ? nil : total
    }

    /// When the app was last opened, as Spotlight records it (Finder's "Last opened").
    public static func lastUsedDate(of app: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, app as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// A listed folder's URL ends in "/", a typed one doesn't; compare without it.
    static func comparablePath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Apps in the Applications folders, for telling whose a shared-looking file is.
    /// Groups are read only for apps of the same maker, the only ones that can share them.
    public static func installedApps(excluding app: URL) -> [AppBundleInfo] {
        let folders = [URL(filePath: "/Applications"), UserDirectories.home.appending(path: "Applications")]
        let excluded = comparablePath(app)
        let vendor = vendorName(of: Bundle(url: app)?.bundleIdentifier)
        return folders.flatMap { folder -> [AppBundleInfo] in
            let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return contents.filter { $0.pathExtension == "app" && comparablePath($0) != excluded }
                .compactMap { url in
                    guard let bundle = Bundle(url: url) else { return nil }
                    let sameMaker = vendor != nil && vendorName(of: bundle.bundleIdentifier) == vendor
                    return AppBundleInfo(
                        url: url,
                        name: url.deletingPathExtension().lastPathComponent,
                        bundleIdentifier: bundle.bundleIdentifier,
                        applicationGroups: sameMaker ? AppBundleInfo.applicationGroups(of: url) : []
                    )
                }
        }
    }
}
#endif
