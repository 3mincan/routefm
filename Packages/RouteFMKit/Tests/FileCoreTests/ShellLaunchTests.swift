import Foundation
import Testing
@testable import FileCore

@Suite struct ShellLaunchTests {
    @Test func startsTheUsersShellWithTheRealHome() {
        let launch = ShellLaunch(
            shell: "/opt/homebrew/bin/fish",
            home: URL(filePath: "/Users/me/", directoryHint: .isDirectory),
            baseEnvironment: ["HOME": "/Users/me/Library/Containers/com.redsoft.routefm/Data", "CFFIXED_USER_HOME": "/x", "USER": "me", "PATH": "/usr/bin:/bin"]
        )
        #expect(launch.executable == "/opt/homebrew/bin/fish")
        #expect(launch.execName == "-fish")
        #expect(launch.environment["HOME"] == "/Users/me")
        #expect(launch.environment["SHELL"] == "/opt/homebrew/bin/fish")
        #expect(launch.environment["CFFIXED_USER_HOME"] == nil)
        #expect(launch.environment["PATH"] == "/usr/bin:/bin")
        #expect(launch.environment["TERM"] == "xterm-256color")
        #expect(launch.arguments.isEmpty)
    }

    @Test func keepsJobControlAndShellHelpersOn() {
        // Unsandboxed: ⌃Z / `fg` work, and gitstatus / Oh My Zsh updates are left to the user's own settings.
        let launch = ShellLaunch(shell: "/bin/zsh", baseEnvironment: [:])
        #expect(launch.arguments.isEmpty)
        #expect(launch.environment["POWERLEVEL9K_DISABLE_GITSTATUS"] == nil)
        #expect(launch.environment["DISABLE_AUTO_UPDATE"] == nil)
        #expect(launch.environment["GITSTATUS_AUTO_INSTALL"] == nil)
    }

    @Test func defaultsToTheLoginShell() {
        #expect(ShellLaunch(shell: "").executable == UserDirectories.loginShell)
        #expect(UserDirectories.loginShell.hasPrefix("/"))
    }

    @Test func listsShellsLoginShellFirst() {
        let shells = ShellLaunch.availableShells(etcShells: "# comment\n/bin/bash\n/bin/zsh\n\n/bin/sh\n")
        #expect(shells.first == UserDirectories.loginShell)
        #expect(Set(shells).isSuperset(of: ["/bin/bash", "/bin/zsh", "/bin/sh"]))
        #expect(shells.count == Set(shells).count)
    }

    @Test func checksGrantedLocations() {
        let locations = [BookmarkStore.Location(url: URL(filePath: "/Users/me", directoryHint: .isDirectory), isStale: false)]
        #expect(locations.grantsAccess(to: URL(filePath: "/Users/me")))
        #expect(locations.grantsAccess(to: URL(filePath: "/Users/me/.oh-my-zsh")))
        #expect(!locations.grantsAccess(to: URL(filePath: "/Users/meow")))
        #expect([BookmarkStore.Location(url: URL(filePath: "/"), isStale: false)].grantsAccess(to: URL(filePath: "/Users/me")))
    }
}
