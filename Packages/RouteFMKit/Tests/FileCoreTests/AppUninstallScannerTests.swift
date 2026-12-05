#if os(macOS)
import Foundation
import Testing
@testable import FileCore

@Suite struct AppUninstallScannerTests {
    let library: URL
    let app: AppBundleInfo

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "AppUninstall-\(UUID().uuidString)")
        library = base.appending(path: "Library")
        app = AppBundleInfo(
            url: base.appending(path: "Applications/Acme Notes.app"),
            name: "Acme Notes",
            bundleIdentifier: "com.acme.notes",
            embeddedIdentifiers: ["com.acme.notes-launcher"],
            applicationGroups: ["ABCDE12345.com.acme.shared"]
        )
        try FileManager.default.createDirectory(at: app.url, withIntermediateDirectories: true)
    }

    private func make(_ path: String, directory: Bool = true, contents: Data = Data("x".utf8)) throws {
        let url = library.appending(path: path)
        try FileManager.default.createDirectory(at: directory ? url : url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !directory { try contents.write(to: url) }
    }

    private func found(_ scanner: AppUninstallScanner) -> [String: AppLeftover.Reason] {
        let prefix = library.standardizedFileURL.path + "/"
        return Dictionary(uniqueKeysWithValues: scanner.findLeftovers(of: app).map {
            ($0.url.standardizedFileURL.path.replacingOccurrences(of: prefix, with: ""), $0.reason)
        })
    }

    @Test func findsWhatTheAppKeepsByIdentifier() throws {
        try make("Application Support/com.acme.notes")
        try make("Caches/com.acme.notes")
        try make("Preferences/com.acme.notes.plist", directory: false)
        try make("Preferences/ByHost/com.acme.notes.0A1B2C.plist", directory: false)
        try make("Containers/com.acme.notes")
        try make("Saved Application State/com.acme.notes.savedState")
        try make("HTTPStorages/com.acme.notes.binarycookies", directory: false)
        try make("Caches/com.acme.notes-launcher")
        try make("Group Containers/ABCDE12345.com.acme.shared")

        let result = found(AppUninstallScanner(libraries: [library]))
        #expect(result.count == 9)
        #expect(result["Caches/com.acme.notes"] == .bundleIdentifier("com.acme.notes"))
        #expect(result["Group Containers/ABCDE12345.com.acme.shared"] == .applicationGroup("ABCDE12345.com.acme.shared"))
        let group = AppUninstallScanner(libraries: [library]).findLeftovers(of: app).first { $0.url.lastPathComponent == "ABCDE12345.com.acme.shared" }
        #expect(group?.isSuggested == false)
    }

    @Test func findsSupportFoldersByNameButLeavesSharedNamesAlone() throws {
        try make("Application Support/Acme Notes")
        try make("Caches/AcmeNotes")
        try make("Preferences/Acme Notes")          // a name alone outside support/caches/logs is no evidence
        try make("Application Support/Acme")        // a different, shorter name

        let result = found(AppUninstallScanner(libraries: [library]))
        #expect(result["Application Support/Acme Notes"] == .appName)
        #expect(result["Caches/AcmeNotes"] == .appName)
        #expect(result["Preferences/Acme Notes"] == nil)
        #expect(result["Application Support/Acme"] == nil)

        let other = AppBundleInfo(url: URL(filePath: "/Applications/Acme Notes.app"), name: "Acme Notes", bundleIdentifier: "com.other.notes")
        #expect(found(AppUninstallScanner(libraries: [library], otherApps: [other]))["Application Support/Acme Notes"] == nil)
    }

    @Test func leavesFilesOfAMoreSpecificInstalledApp() throws {
        try make("Caches/com.acme.notes.beta")
        try make("Caches/com.acme.notes.helper")
        try make("Caches/com.acme.notesextra")       // not a dot-separated child of the identifier
        let beta = AppBundleInfo(url: URL(filePath: "/Applications/Acme Notes Beta.app"), name: "Acme Notes Beta", bundleIdentifier: "com.acme.notes.beta")

        let result = found(AppUninstallScanner(libraries: [library], otherApps: [beta]))
        #expect(result["Caches/com.acme.notes.beta"] == nil)
        #expect(result["Caches/com.acme.notes.helper"] != nil)
        #expect(result["Caches/com.acme.notesextra"] == nil)
    }

    @Test func leavesAGroupAnotherAppOfTheMakerUses() throws {
        try make("Group Containers/ABCDE12345.com.acme.shared")
        let sibling = AppBundleInfo(url: URL(filePath: "/Applications/Acme Mail.app"), name: "Acme Mail", bundleIdentifier: "com.acme.mail",
                                    applicationGroups: ["ABCDE12345.com.acme.shared"])
        #expect(found(AppUninstallScanner(libraries: [library], otherApps: [sibling])).isEmpty)
    }

    @Test func findsTheAppInItsMakersFolder() throws {
        let chrome = AppBundleInfo(url: URL(filePath: "/Applications/Google Chrome.app"), name: "Google Chrome", bundleIdentifier: "com.google.Chrome")
        try make("Application Support/Google/Chrome")
        try make("Application Support/Google/GoogleUpdater")
        let leftovers = AppUninstallScanner(libraries: [library]).findLeftovers(of: chrome).map(\.url.lastPathComponent)
        #expect(leftovers == ["Chrome"])
    }

    @Test func doesNotTreatItselfAsAnotherInstalledApp() {
        #expect(AppUninstallScanner.comparablePath(URL(filePath: "/Applications/A.app/")) == AppUninstallScanner.comparablePath(URL(filePath: "/Applications/A.app")))
    }

    @Test func findsALaunchAgentByTheProgramItRuns() throws {
        let program = app.url.appending(path: "Contents/MacOS/agent").path(percentEncoded: false)
        let job = try PropertyListSerialization.data(fromPropertyList: ["Label": "acme.sync", "ProgramArguments": [program]], format: .xml, options: 0)
        try make("LaunchAgents/acme.sync.plist", directory: false, contents: job)
        let unrelated = try PropertyListSerialization.data(fromPropertyList: ["Label": "x", "Program": "/usr/bin/true"], format: .xml, options: 0)
        try make("LaunchAgents/other.plist", directory: false, contents: unrelated)

        let result = found(AppUninstallScanner(libraries: [library]))
        #expect(result["LaunchAgents/acme.sync.plist"] == .launchJob)
        #expect(result["LaunchAgents/other.plist"] == nil)
    }

    @Test func findsCrashReportsByExecutableName() throws {
        try make("Logs/DiagnosticReports/Acme Notes-2026-11-01-101010.ips", directory: false)
        try make("Logs/DiagnosticReports/Other-2026-11-01-101010.ips", directory: false)
        let result = found(AppUninstallScanner(libraries: [library]))
        #expect(result.keys.sorted() == ["Logs/DiagnosticReports/Acme Notes-2026-11-01-101010.ips"])
    }

    @Test func measuresFolders() throws {
        try make("Caches/com.acme.notes/blob", directory: false, contents: Data(count: 100_000))
        let size = AppUninstallScanner.allocatedSize(of: library.appending(path: "Caches/com.acme.notes"))
        #expect((size ?? 0) >= 100_000)
    }

    @Test func refusesAppleApps() {
        #expect(AppBundleInfo(url: URL(filePath: "/Applications/Safari.app"), name: "Safari", bundleIdentifier: "com.apple.Safari").isApple)
        #expect(!app.isApple)
    }

    @Test func readsARealBundle() throws {
        let contents = app.url.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "com.acme.notes", "CFBundleShortVersionString": "2.1", "CFBundlePackageType": "APPL",
        ], format: .xml, options: 0)
        try info.write(to: contents.appending(path: "Info.plist"))
        let read = try #require(AppBundleInfo(appURL: app.url))
        #expect(read.bundleIdentifier == "com.acme.notes")
        #expect(read.version == "2.1")
        #expect(read.name == "Acme Notes")
    }
}
#endif
