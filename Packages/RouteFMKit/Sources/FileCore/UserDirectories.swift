import Foundation

public enum UserDirectories {
    /// The user's real home folder (`/Users/<name>`).
    ///
    /// Inside the sandbox `NSHomeDirectory()` points at the app container, so this reads the
    /// user database instead. Listing it still needs a bookmark from a user pick (see `BookmarkStore`).
    public static var home: URL {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(filePath: String(cString: directory), directoryHint: .isDirectory)
        }
        return URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
    }

    /// Whether a listing error means the sandbox lacks permission (rather than the folder missing).
    public static func isPermissionError(_ error: Error) -> Bool {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, CocoaError.fileReadNoPermission.rawValue),
             (NSCocoaErrorDomain, CocoaError.fileWriteNoPermission.rawValue),
             (NSPOSIXErrorDomain, Int(EPERM)),
             (NSPOSIXErrorDomain, Int(EACCES)):
            return true
        default:
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error {
                return isPermissionError(underlying)
            }
            return false
        }
    }
}
