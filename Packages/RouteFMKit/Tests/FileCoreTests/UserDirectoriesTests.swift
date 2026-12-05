import Foundation
import Testing
@testable import FileCore

@Suite struct UserDirectoriesTests {
    @Test func homeIsTheRealUserFolder() {
        let path = UserDirectories.home.path(percentEncoded: false)
        #expect(path.hasPrefix("/"))
        #expect(!path.contains("/Library/Containers/"))
        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test func recognisesPermissionErrors() {
        #expect(UserDirectories.isPermissionError(CocoaError(.fileReadNoPermission)))
        #expect(UserDirectories.isPermissionError(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadUnknown.rawValue, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)),
        ])
        #expect(UserDirectories.isPermissionError(wrapped))
        #expect(!UserDirectories.isPermissionError(CocoaError(.fileReadNoSuchFile)))
    }

    @Test func listingAProtectedFolderThrowsAPermissionError() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "UserDirectoriesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        let error = await #expect(throws: (any Error).self) {
            try await DirectoryLister().contents(of: root)
        }
        #expect(error.map(UserDirectories.isPermissionError) == true)
    }
}
