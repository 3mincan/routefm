import AppKit

/// The app's own language, overriding the Mac's (like System Settings › Language & Region › Applications).
/// Stored as `AppleLanguages` in the app's defaults; it takes effect on the next launch.
enum AppLanguage: String, CaseIterable, Identifiable {
    /// The Mac's language, or English when RouteFM doesn't have it.
    case system = ""
    case english = "en"
    case turkish = "tr"
    case german = "de"
    case japanese = "ja"
    case french = "fr"
    case spanish = "es"
    case chineseSimplified = "zh-Hans"

    var id: Self { self }

    /// Each language in its own name, so it can be found whatever language the app is in.
    var nativeName: String {
        switch self {
        case .system: ""
        case .english: "English"
        case .turkish: "Türkçe"
        case .german: "Deutsch"
        case .japanese: "日本語"
        case .french: "Français"
        case .spanish: "Español"
        case .chineseSimplified: "简体中文"
        }
    }

    private static let key = "AppleLanguages"

    /// The language chosen in Settings (not the global list the app also sees under the same key).
    static var current: AppLanguage {
        guard let id = Bundle.main.bundleIdentifier,
              let languages = UserDefaults.standard.persistentDomain(forName: id)?[key] as? [String],
              let first = languages.first else { return .system }
        return AppLanguage(rawValue: first) ?? .system
    }

    func apply() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else {
            UserDefaults.standard.set([rawValue], forKey: Self.key)
        }
    }

    /// Opens a new instance of the app and quits this one.
    @MainActor
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}
