#if DEBUG
import AICore
import AppKit
import DeviceCore
import ImageIO
import RemoteCore
import SwiftUI
import UniformTypeIdentifiers

/// Renders marketing screenshots of the real window (website, App Store) without screen-recording access.
///
/// Debug builds only. Run the app with `ROUTEFM_SCREENSHOTS=<output folder>` and `ROUTEFM_DEMO=<demo folder>`
/// (optionally `ROUTEFM_SCENES=files,ai`); each scene sets up the window with demo data, writes
/// `<scene>.png` and the app quits. The demo folder shows up as `/Users/alex` in the path bar.
@MainActor
enum ScreenshotMode {
    private static var demoRoot: String?
    static let demoHome = "/Users/alex"

    static func displayPath(_ path: String) -> String {
        guard let demoRoot, path.hasPrefix(demoRoot) else { return path }
        return demoHome + path.dropFirst(demoRoot.count)
    }

    static func runIfRequested(_ model: AppModel) async {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["ROUTEFM_SCREENSHOTS"], let demo = environment["ROUTEFM_DEMO"] else { return }
        let outputURL = URL(filePath: output, directoryHint: .isDirectory)
        let demoURL = URL(filePath: demo, directoryHint: .isDirectory).resolvingSymlinksInPath()
        demoRoot = demoURL.path(percentEncoded: false).replacing(/\/$/, with: "")
        try? FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        let only = environment["ROUTEFM_SCENES"].map { Set($0.split(separator: ",").map(String.init)) }

        try? await Task.sleep(for: .seconds(1))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        // 1440×900 is 2880×1800 pixels at 2x — the App Store's 16:10 size.
        window.setContentSize(NSSize(width: 1440, height: 900))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()

        let context = ScreenshotContext(model: model, demo: demoURL, window: window)
        for scene in ScreenshotScene.all where only?.contains(scene.name) ?? true {
            NSApp.appearance = NSAppearance(named: scene.isDark ? .darkAqua : .aqua)
            context.reset()
            await scene.configure(context)
            try? await Task.sleep(for: .seconds(scene.settle))
            write(window.contentView?.superview, to: outputURL.appending(path: "\(scene.name).png"))
            for (name, view) in context.extraCaptures {
                write(view.superview ?? view, to: outputURL.appending(path: "\(scene.name)-\(name).png"))
            }
            context.closeExtras()
        }
        NSApp.terminate(nil)
    }

    /// A view (the window's frame view includes the title bar) at the screen's backing scale.
    static func write(_ view: NSView?, to url: URL) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// What a scene works with; also collects extra windows (e.g. a plan review) to capture on their own.
@MainActor
final class ScreenshotContext {
    let model: AppModel
    let demo: URL
    let window: NSWindow
    private(set) var extraCaptures: [(String, NSView)] = []
    private var extraWindows: [NSWindow] = []

    init(model: AppModel, demo: URL, window: NSWindow) {
        self.model = model
        self.demo = demo
        self.window = window
    }

    func folder(_ path: String) -> URL { demo.appending(path: path, directoryHint: .isDirectory) }

    func reset() {
        for pane in [model.leftPane, model.rightPane] {
            pane.kind = .files
            pane.isPreviewVisible = false
            pane.isAICommandVisible = false
            pane.remote = nil
        }
        model.activePanelIsLeft = true
    }

    /// Opens `folder` in `pane` and, once listed, selects the items whose names pass `select`.
    func show(_ path: String, in pane: PaneModel, select: @escaping (String) -> Bool = { _ in false }) async {
        let url = folder(path)
        pane.files.open(url, recordHistory: false)
        // Wait for this folder's listing, not the previous scene's.
        for _ in 0..<30 where pane.files.items.first?.url.deletingLastPathComponent().standardizedFileURL != url.standardizedFileURL {
            try? await Task.sleep(for: .milliseconds(100))
        }
        pane.files.selection = Set(pane.files.items.filter { select($0.name) }.map(\.id))
    }

    /// Types into the first editable text field (the AI command bar), as if the user had.
    func type(_ text: String) async {
        try? await Task.sleep(for: .milliseconds(500))
        guard let field = window.contentView.flatMap(Self.editableField) else { return }
        window.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Shows `view` in its own borderless window (behind the main one) and captures it as `<scene>-<name>.png`.
    func captureSeparately<V: View>(_ name: String, _ view: V) {
        let hosting = NSHostingView(rootView: view.environment(model))
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.backgroundColor = .windowBackgroundColor
        window.setFrameOrigin(self.window.frame.origin)
        window.order(.below, relativeTo: self.window.windowNumber)
        extraWindows.append(window)
        extraCaptures.append((name, hosting))
    }

    func closeExtras() {
        extraWindows.forEach { $0.orderOut(nil) }
        extraWindows = []
        extraCaptures = []
    }

    private static func editableField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for subview in view.subviews {
            if let field = editableField(in: subview) { return field }
        }
        return nil
    }
}

/// One screenshot: how to set up the window before it's captured.
@MainActor
struct ScreenshotScene {
    let name: String
    var isDark = true
    var settle: Double = 1.5
    let configure: @MainActor (ScreenshotContext) async -> Void

    static let all: [ScreenshotScene] = [
        ScreenshotScene(name: "files") { context in
            await context.show("Downloads", in: context.model.leftPane) { $0.hasPrefix("Screenshot") }
            await context.show("Documents", in: context.model.rightPane)
        },
        ScreenshotScene(name: "files-light", isDark: false) { context in
            await context.show("Downloads", in: context.model.leftPane) { $0.hasPrefix("Screenshot") }
            await context.show("Documents", in: context.model.rightPane)
        },
        ScreenshotScene(name: "ai", settle: 2) { context in
            await context.show("Downloads", in: context.model.leftPane)
            await context.show("Documents", in: context.model.rightPane)
            context.model.leftPane.isAICommandVisible = true
            await context.type("Put the screenshots in a folder and trash the old invoices")
            let plan = DemoData.plan(in: context.folder("Downloads"))
            context.captureSeparately("plan", PlanReviewView(plan: plan, directory: context.folder("Downloads")) { _ in })
        },
        ScreenshotScene(name: "remote", settle: 2) { context in
            await context.show("Projects/Website Redesign", in: context.model.leftPane)
            context.model.rightPane.remote = RemotePanelModel(connection: DemoData.server, source: DemoRemoteSource(), path: "/var/www/routefm.com")
            context.model.rightPane.kind = .remote
        },
        ScreenshotScene(name: "phone", settle: 2.5) { context in
            context.model.phone.showDemo(name: "Alex’s iPhone", items: DemoData.phoneItems(from: context.folder("Photos/Trips")),
                                         thumbnails: DemoData.phoneThumbnails(from: context.folder("Photos/Trips")))
            context.model.leftPane.kind = .phone
            await context.show("Photos", in: context.model.rightPane)
            context.model.activePanelIsLeft = true
        },
    ]
}

/// Made-up content for the scenes.
@MainActor
enum DemoData {
    static func plan(in downloads: URL) -> OperationPlan {
        let screenshots = downloads.appending(path: "Screenshots", directoryHint: .isDirectory)
        let shots = ["Screenshot 2026-10-02 at 09.41.12.png", "Screenshot 2026-10-03 at 14.08.55.png",
                     "Screenshot 2026-10-07 at 11.22.03.png", "Screenshot 2026-10-09 at 16.47.31.png",
                     "Screenshot 2026-10-12 at 10.05.19.png"]
        var steps = [PlanStep(id: 0, operation: .createDirectory(screenshots), reason: "A home for the five screenshots")]
        for (index, name) in shots.enumerated() {
            steps.append(PlanStep(id: index + 1, operation: .move(from: downloads.appending(path: name), toFolder: screenshots), reason: "Screenshot"))
        }
        steps.append(PlanStep(id: 6, operation: .moveToTrash(downloads.appending(path: "Invoice-2026-0917.pdf")), reason: "Older invoice; the October one replaces it"))
        return OperationPlan(summary: "Tidy up Downloads", steps: steps)
    }

    static var server: RemoteConnection {
        var connection = RemoteConnection(name: "routefm.com", kind: .sftp)
        connection.host = "routefm.com"
        connection.username = "deploy"
        return connection
    }

    static func phoneItems(from folder: URL) -> [DeviceMediaItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
        return files.sorted { $0.lastPathComponent > $1.lastPathComponent }.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return DeviceMediaItem(id: url.lastPathComponent, name: url.lastPathComponent, contentType: .heic,
                                   size: Int64((values?.fileSize ?? 0) * 9), creationDate: values?.contentModificationDate,
                                   pixelWidth: 4032, pixelHeight: 3024)
        }
    }

    static func phoneThumbnails(from folder: URL) -> [DeviceMediaItem.ID: Data] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var thumbnails: [DeviceMediaItem.ID: Data] = [:]
        for url in files {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 128,
                  ] as CFDictionary) else { continue }
            thumbnails[url.lastPathComponent] = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:])
        }
        return thumbnails
    }
}

/// A web server's folder, listed from memory.
struct DemoRemoteSource: RemoteFileSource {
    let rootPath = "/var/www/routefm.com"

    func list(_ path: String) async throws -> [RemoteItem] {
        let day: TimeInterval = 86_400
        let now = Date()
        let entries: [(String, Bool, Int64?, TimeInterval)] = [
            ("assets", true, nil, 2), ("blog", true, nil, 9), ("downloads", true, nil, 1),
            ("index.html", false, 18_420, 1), ("privacy.html", false, 9_870, 3), ("support.html", false, 11_240, 3),
            ("404.html", false, 2_310, 30), ("robots.txt", false, 64, 60), ("sitemap.xml", false, 1_204, 1),
            ("favicon.png", false, 6_028, 30), ("og-image.png", false, 248_310, 4), ("appcast.xml", false, 3_912, 1),
        ]
        return entries.map { name, isDirectory, size, age in
            RemoteItem(name: name, path: RemotePath.join(path, name), isDirectory: isDirectory, size: size, modified: now - age * day)
        }
    }

    func download(_ path: String, to local: URL) async throws { throw RemoteError.notFound }
    func upload(_ local: URL, to path: String) async throws { throw RemoteError.notFound }
    func createDirectory(_ path: String) async throws { throw RemoteError.notFound }
    func delete(_ item: RemoteItem) async throws { throw RemoteError.notFound }
    func rename(_ item: RemoteItem, to newPath: String) async throws { throw RemoteError.notFound }
    func disconnect() async {}
}
#endif
