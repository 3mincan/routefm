import FileCore
import SwiftUI
import UIKit

@main
struct RouteFMApp: App {
    /// Which tab is showing; the screenshot mode picks one before the first frame.
    enum TabChoice: Hashable { case browse, mac, settings }

    @State private var model: AppModel
    @State private var browser: BrowserModel
    @State private var tab: TabChoice = .browse
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        if ScreenshotScene.current == .servers { ScreenshotScene.seedDemoServers() }
        #endif
        let model = AppModel()
        _model = State(initialValue: model)
        _browser = State(initialValue: BrowserModel(connections: model.remoteConnections))
        #if DEBUG
        // Marketing screenshots: the scene picks the tab to open.
        if ScreenshotScene.current == .mac { _tab = State(initialValue: .mac) }
        #endif
        Task.detached(priority: .background) { AppTrash.standard.purge() }
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                Tab("Browse", systemImage: "folder", value: TabChoice.browse) {
                    BrowseView()
                }
                Tab("Mac", systemImage: "laptopcomputer.and.iphone", value: TabChoice.mac) {
                    NavigationStack { MacAccessView() }
                }
                Tab("Settings", systemImage: "gear", value: TabChoice.settings) {
                    SettingsView()
                }
            }
            .environment(model)
            .environment(browser)
            .themedWindow()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await model.resumeSharingWithMac(deviceName: UIDevice.current.name) }
            case .background:
                model.pauseSharingWithMac()
                if !browser.transfers.isRunning { browser.sessions.disconnectAll() }
            default: break
            }
        }
    }
}
