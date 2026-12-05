import Dispatch
import Foundation

/// Reports changes to one folder's entries (added, removed, renamed) so a listing can follow the disk
/// without the user leaving and re-entering the folder. Uses a kqueue vnode source, which needs only
/// read access to the folder itself and works inside the sandbox on macOS and iOS.
public enum DirectoryWatcher {
    /// Yields once per burst of changes; events that arrive while the consumer is busy collapse into
    /// one. Finishes when the folder cannot be opened, or is deleted or moved away.
    public static func changes(of directory: URL) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let descriptor = open(directory.path, O_EVTONLY)
            guard descriptor >= 0 else {
                continuation.finish()
                return
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .delete, .rename, .link, .extend, .attrib],
                queue: DispatchQueue(label: "RouteFM.DirectoryWatcher", qos: .utility)
            )
            let box = SourceBox(source)
            source.setEventHandler { [box] in
                let events = box.source.data
                continuation.yield()
                // The folder itself went away: its listing can no longer change.
                if !events.isDisjoint(with: [.delete, .rename]) {
                    continuation.finish()
                }
            }
            source.setCancelHandler {
                close(descriptor)
            }
            continuation.onTermination = { _ in
                box.source.cancel()
            }
            source.resume()
        }
    }
}

/// Dispatch sources are thread-safe; this only lets the handlers capture one under strict concurrency.
private final class SourceBox: @unchecked Sendable {
    let source: any DispatchSourceFileSystemObject

    init(_ source: any DispatchSourceFileSystemObject) {
        self.source = source
    }
}
