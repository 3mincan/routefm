import Foundation

/// How to start the user's own shell in the Terminal pane, so their dotfiles (`~/.zshrc`, Oh My Zsh,
/// `~/.bash_profile`, …) load and git, Homebrew and downloaded tools run as in Terminal.app.
/// The Mac app is unsandboxed, so the shell is a normal child process with the user's own permissions.
public struct ShellLaunch: Equatable, Sendable {
    public let executable: String
    /// `-zsh` style name, which makes the shell a login shell (reads `.zprofile`/`.bash_profile`).
    public let execName: String
    public let arguments: [String]
    public let environment: [String: String]

    public init(shell: String? = nil, home: URL = UserDirectories.home, baseEnvironment: [String: String] = ProcessInfo.processInfo.environment) {
        let shell = shell.flatMap { $0.isEmpty ? nil : $0 } ?? UserDirectories.loginShell
        executable = shell
        let name = (shell as NSString).lastPathComponent
        execName = "-" + name
        arguments = []
        var environment = baseEnvironment
        // Variables that describe RouteFM's own process (or a container, if one is ever set) aren't the shell's.
        for key in ["CFFIXED_USER_HOME", "APP_SANDBOX_CONTAINER_ID", "XPC_SERVICE_NAME", "__CFBundleIdentifier"] {
            environment[key] = nil
        }
        let homePath = home.path(percentEncoded: false)
        environment["HOME"] = homePath.count > 1 && homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        environment["SHELL"] = shell
        environment["USER"] = environment["USER"] ?? NSUserName()
        environment["LOGNAME"] = environment["USER"]
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "RouteFM"
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        self.environment = environment
    }

    /// `/etc/shells` entries that exist, the login shell first.
    public static func availableShells(etcShells: String? = try? String(contentsOfFile: "/etc/shells", encoding: .utf8)) -> [String] {
        let listed = (etcShells ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("/") }
        var shells = [UserDirectories.loginShell]
        for shell in listed where !shells.contains(shell) { shells.append(shell) }
        return shells
    }
}

extension UserDirectories {
    /// The user's login shell from the user database (e.g. `/bin/zsh`).
    public static var loginShell: String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let path = String(cString: shell)
            if !path.isEmpty { return path }
        }
        return "/bin/zsh"
    }
}

extension Sequence<BookmarkStore.Location> {
    /// Whether one of these granted locations contains `url` (or is it).
    public func grantsAccess(to url: URL) -> Bool {
        let target = url.standardizedFileURL.resolvingSymlinksInPath().path
        return contains { location in
            let base = location.url.standardizedFileURL.resolvingSymlinksInPath().path
            return target == base || target.hasPrefix(base == "/" ? "/" : base + "/")
        }
    }
}

extension UserDirectories {
    /// The user's short account name (e.g. for logging in to this Mac over SSH).
    public static var userName: String {
        if let entry = getpwuid(getuid()), let name = entry.pointee.pw_name {
            return String(cString: name)
        }
        return NSUserName()
    }
}
