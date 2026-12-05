import Foundation
import Observation
import RemoteCore

/// Items the user chose to route; the Route sheet asks where they go.
struct RouteRequest: Identifiable {
    let id = UUID()
    let items: [RouteItem]
    let source: BrowseRoute
    /// The column they were picked in (the iPad's other column is offered first).
    let column: BrowseColumn
}

/// State of the Browse tab: its columns, server connections, transfers and the pending route.
@MainActor
@Observable
final class BrowserModel {
    let columns = [BrowseColumn(), BrowseColumn()]
    let sessions: RemoteSessions
    let transfers: TransferCenter
    var routing: RouteRequest?

    init(connections: RemoteConnections) {
        sessions = RemoteSessions(connections: connections)
        transfers = TransferCenter(sessions: sessions)
        #if DEBUG
        // UI checks: `-browseDevice` opens RouteFM's own folder in the first column. Marketing
        // screenshots (`ROUTEFM_SCREENSHOT_SCENE`) start there, and on iPad in both columns.
        if ProcessInfo.processInfo.arguments.contains("-browseDevice") { columns[0].path = [.local(.documentsDirectory)] }
        if ProcessInfo.processInfo.environment["ROUTEFM_SCREENSHOT_SCENE"] != nil {
            let documents = URL.documentsDirectory
            columns[0].path = [.local(documents.appending(path: "Downloads", directoryHint: .isDirectory))]
            columns[1].path = [.local(documents.appending(path: "Documents", directoryHint: .isDirectory))]
        }
        #endif
    }

    func otherColumn(than column: BrowseColumn) -> BrowseColumn {
        columns[0] === column ? columns[1] : columns[0]
    }

    /// Where a route's items are expected to go by default: the other iPad column's folder.
    func suggestedDestination(for request: RouteRequest, isSplit: Bool) -> BrowseRoute? {
        guard isSplit, let other = otherColumn(than: request.column).current, other != request.source else { return nil }
        return other
    }
}
