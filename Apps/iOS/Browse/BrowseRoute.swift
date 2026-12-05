import Foundation
import Observation

/// A folder a browse column can show: on this device, or on a saved server.
enum BrowseRoute: Hashable {
    case local(URL)
    /// `path` is empty for the server's start folder.
    case remote(server: UUID, path: String)
}

/// One browse column: its navigation stack. iPhone has one; iPad shows two side by side.
@MainActor
@Observable
final class BrowseColumn {
    var path: [BrowseRoute] = []

    /// The folder the column shows, if any (not the Locations list); the iPad's other column routes here.
    var current: BrowseRoute? { path.last }
}
