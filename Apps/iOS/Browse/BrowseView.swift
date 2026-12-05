import SwiftUI

/// The Browse tab: one column on iPhone, two side by side on iPad (drag between them, or route to the
/// other one). A running transfer shows at the bottom.
struct BrowseView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var browser = browser
        Group {
            if sizeClass == .regular {
                HStack(spacing: 0) {
                    BrowseColumnView(column: browser.columns[0])
                    Divider().ignoresSafeArea()
                    BrowseColumnView(column: browser.columns[1])
                }
            } else {
                BrowseColumnView(column: browser.columns[0])
            }
        }
        .overlay(alignment: .bottom) {
            if let progress = browser.transfers.progress {
                TransferBadge(title: progress.title, done: progress.done, total: progress.total, onStop: browser.transfers.cancel)
                    .padding(.bottom, 44)
            }
        }
        .sheet(item: $browser.routing) { request in
            RouteSheet(request: request)
        }
        .alert("Some items could not be changed", isPresented: Binding { browser.transfers.failure != nil } set: { if !$0 { browser.transfers.failure = nil } }) {
        } message: {
            Text(browser.transfers.failure ?? "")
        }
    }
}

/// One navigation stack: Locations, then folders on this device or on servers.
struct BrowseColumnView: View {
    @Bindable var column: BrowseColumn

    var body: some View {
        NavigationStack(path: $column.path) {
            LocationsView()
                .navigationDestination(for: BrowseRoute.self) { route in
                    switch route {
                    case .local(let url):
                        LocalFolderView(url: url, column: column)
                    case .remote(let server, let path):
                        RemoteFolderView(server: server, path: path, column: column)
                    }
                }
        }
    }
}
