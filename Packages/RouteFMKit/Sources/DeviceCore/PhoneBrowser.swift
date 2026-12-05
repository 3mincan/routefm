import Foundation
import ImageCaptureCore
import LinkCore
import Network
import Observation
import UniformTypeIdentifiers

/// Finds iPhones, iPads and cameras and exposes their photos and videos.
///
/// Cable: ImageCaptureCore. iPhones only share their camera roll while unlocked and after
/// "Trust This Computer"; `state` reports `.locked` until then.
/// Wi‑Fi (macOS): phones running RouteFM with "Wireless access" on, signed into the same Apple
/// Account (see `LinkPairing`). Other phones are not reachable wirelessly and need the cable.
@MainActor
@Observable
public final class PhoneBrowser {
    public struct Device: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let systemImage: String
        public let isWireless: Bool
    }

    public enum State: Equatable, Sendable {
        case noDevice
        case connecting
        case locked
        case loading(percent: Int)
        case ready
        /// A Wi‑Fi phone went away (screen locked, app closed); its list is kept until it comes back.
        case reconnecting
        case failed(String)
    }

    public enum Failure: LocalizedError {
        case itemUnavailable
        case downloadFailed

        public var errorDescription: String? {
            switch self {
            case .itemUnavailable: String(localized: "The item is no longer on the device.")
            case .downloadFailed: String(localized: "The file could not be copied from the device.")
            }
        }
    }

    public private(set) var devices: [Device] = []
    public private(set) var selectedDeviceID: String?
    public private(set) var state: State = .noDevice
    public private(set) var items: [DeviceMediaItem] = []
    /// Set when a phone is advertising RouteFM nearby but cannot be paired (another Apple Account).
    public private(set) var wirelessHint: String?

    @ObservationIgnored private let browser = ICDeviceBrowser()
    @ObservationIgnored private let delegate = Delegate()
    @ObservationIgnored private var cameras: [String: ICCameraDevice] = [:]
    @ObservationIgnored private var files: [DeviceMediaItem.ID: ICCameraFile] = [:]
    @ObservationIgnored private var thumbnails: [DeviceMediaItem.ID: Data] = [:]
    @ObservationIgnored private var linkBrowser: NWBrowser?
    @ObservationIgnored private var linkClients: [Device.ID: LinkClient] = [:]
    @ObservationIgnored private var linkConnecting: Set<String> = []
    @ObservationIgnored private var linkEndpoints: [Device.ID: NWEndpoint] = [:]
    @ObservationIgnored private var linkSecret: Data?
    /// Item ID → (device, the phone's own ID for it).
    @ObservationIgnored private var linkItems: [DeviceMediaItem.ID: (device: Device.ID, id: String)] = [:]

    #if DEBUG
    /// Marketing screenshots: shows a made-up phone with these items, without any device attached.
    public func showDemo(name: String, items: [DeviceMediaItem], thumbnails: [DeviceMediaItem.ID: Data]) {
        devices = [Device(id: "demo", name: name, systemImage: "iphone.radiowaves.left.and.right", isWireless: true)]
        selectedDeviceID = "demo"
        self.items = items
        self.thumbnails = thumbnails
        state = .ready
    }
    #endif

    public init() {
        delegate.owner = self
        browser.delegate = delegate
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
    }

    /// Starts watching for devices; safe to call repeatedly.
    public func start() {
        if !browser.isBrowsing { browser.start() }
        #if os(macOS)
        startWireless()
        #endif
    }

    public func select(_ id: Device.ID) {
        selectedDeviceID = id
        items = []
        files = [:]
        linkItems = [:]
        thumbnails = [:]
        #if os(macOS)
        if let client = linkClients[id] {
            loadWireless(from: client, deviceID: id)
            return
        }
        #endif
        guard let camera = cameras[id] else { return }
        camera.delegate = delegate
        if camera.hasOpenSession {
            catalogDidChange(camera)
        } else {
            state = .connecting
            camera.requestOpenSession()
        }
    }

    /// Copies an item into `directory` and returns the new file's URL.
    public func download(_ id: DeviceMediaItem.ID, to directory: URL, overwrite: Bool = false) async throws -> URL {
        if let link = linkItems[id] {
            guard let client = linkClients[link.device] else { throw Failure.itemUnavailable }
            do {
                return try await client.download(link.id, to: directory, overwrite: overwrite)
            } catch {
                connectionFailed(link.device, error)
                throw error
            }
        }
        guard let file = files[id] else { throw Failure.itemUnavailable }
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: directory,
            .overwrite: overwrite,
        ]
        let filename: String = try await withCheckedThrowingContinuation { continuation in
            _ = file.requestDownload(options: options) { filename, error in
                if let filename, error == nil {
                    continuation.resume(returning: filename)
                } else {
                    continuation.resume(throwing: error ?? Failure.downloadFailed)
                }
            }
        }
        return directory.appending(path: filename)
    }

    /// Copies items into `directory`, one by one. For a Wi‑Fi phone the copy is announced first, so the
    /// phone keeps sending with its screen locked; if the phone drops off anyway, the copy waits for it
    /// to come back (up to five minutes) and resumes with the item that failed.
    /// Returns the new files.
    @discardableResult
    public func copy(
        _ ids: [DeviceMediaItem.ID],
        to directory: URL,
        progress: @MainActor (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> [URL] {
        var copied: [URL] = []
        let wirelessDevice = ids.first.flatMap { linkItems[$0]?.device }
        if let wirelessDevice {
            try? await linkClients[wirelessDevice]?.beginTransfer(itemCount: ids.count)
        }
        for (index, id) in ids.enumerated() {
            var retries = 0
            while true {
                do {
                    copied.append(try await download(id, to: directory))
                    break
                } catch {
                    #if os(macOS)
                    guard let device = wirelessDevice, retries < 3, await waitForReconnection(device, timeout: .seconds(300)) else { throw error }
                    retries += 1
                    try? await linkClients[device]?.beginTransfer(itemCount: ids.count - index)
                    #else
                    throw error
                    #endif
                }
            }
            progress(index + 1, ids.count)
        }
        if let wirelessDevice {
            try? await linkClients[wirelessDevice]?.endTransfer()
        }
        return copied
    }

    /// A local copy for previewing, cached in the app's Caches directory.
    public func previewFile(for item: DeviceMediaItem) async throws -> URL {
        let directory = URL.cachesDirectory
            .appending(path: "DevicePreview", directoryHint: .isDirectory)
            .appending(path: item.id.replacing("/", with: "_"), directoryHint: .isDirectory)
        let cached = directory.appending(path: item.name)
        if FileManager.default.fileExists(atPath: cached.path(percentEncoded: false)) { return cached }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try await download(item.id, to: directory, overwrite: true)
    }

    /// JPEG thumbnail data, fetched once per item.
    public func thumbnail(for id: DeviceMediaItem.ID) async -> Data? {
        if let data = thumbnails[id] { return data }
        if let link = linkItems[id] {
            guard let client = linkClients[link.device] else { return nil }
            do {
                let data = try await client.thumbnail(for: link.id, maxPixelSize: 128)
                thumbnails[id] = data
                return data
            } catch {
                connectionFailed(link.device, error)
                return nil
            }
        }
        guard let file = files[id] else { return nil }
        let data: Data? = await withCheckedContinuation { continuation in
            file.requestThumbnailData(options: nil) { data, _ in
                continuation.resume(returning: data)
            }
        }
        thumbnails[id] = data
        return data
    }

    // MARK: Events (main actor)

    fileprivate func deviceAdded(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice, let id = camera.uuidString, cameras[id] == nil else { return }
        cameras[id] = camera
        devices.append(Device(
            id: id,
            name: camera.name ?? "Device",
            systemImage: camera.systemSymbolName ?? "iphone",
            isWireless: false
        ))
        if selectedDeviceID == nil { select(id) }
    }

    fileprivate func deviceRemoved(_ device: ICDevice) {
        guard let id = device.uuidString, cameras.removeValue(forKey: id) != nil else { return }
        removeDevice(id)
    }

    private func removeDevice(_ id: Device.ID) {
        linkEndpoints[id] = nil
        devices.removeAll { $0.id == id }
        guard selectedDeviceID == id else { return }
        selectedDeviceID = nil
        items = []
        files = [:]
        state = .noDevice
        if let next = devices.first { select(next.id) }
    }

    fileprivate func sessionOpened(_ device: ICDevice, error: Error?) {
        guard device.uuidString == selectedDeviceID else { return }
        if let error {
            state = .failed(error.localizedDescription)
        } else if let camera = device as? ICCameraDevice {
            catalogDidChange(camera)
        }
    }

    fileprivate func catalogDidChange(_ camera: ICCameraDevice, isComplete: Bool = false) {
        guard camera.uuidString == selectedDeviceID, let deviceID = camera.uuidString else { return }
        if camera.isAccessRestrictedAppleDevice {
            state = .locked
            return
        }
        // Items arrive in many small batches while the catalog loads; rebuilding on each
        // would be quadratic for large camera rolls, so only report progress until it completes.
        let percent = camera.contentCatalogPercentCompleted
        guard isComplete || percent >= 100 else {
            state = .loading(percent: Int(percent))
            return
        }
        var files: [DeviceMediaItem.ID: ICCameraFile] = [:]
        var items: [DeviceMediaItem] = []
        for case let file as ICCameraFile in camera.mediaFiles ?? [] {
            let id = "\(deviceID)/\(file.ptpObjectHandle)"
            files[id] = file
            items.append(DeviceMediaItem(
                id: id,
                name: file.name ?? "Untitled",
                contentType: file.uti.flatMap(UTType.init),
                size: file.fileSize,
                creationDate: file.exifCreationDate ?? file.creationDate,
                duration: file.duration > 0 ? file.duration : nil,
                pixelWidth: file.width,
                pixelHeight: file.height
            ))
        }
        self.files = files
        self.items = items.newestFirst()
        state = .ready
    }
}

#if os(macOS)
// MARK: Wi‑Fi (RouteFM on the phone)

extension PhoneBrowser {
    private func startWireless() {
        guard linkBrowser == nil else { return }
        guard let secret = LinkPairing.secret(createIfMissing: true) else {
            // Not signed into iCloud: no shared secret, so only the cable works.
            return
        }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: linkServiceType, domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let endpoints = results.map(\.endpoint)
            Task { @MainActor in self?.linkResultsChanged(endpoints, secret: secret) }
        }
        browser.start(queue: .main)
        linkBrowser = browser
    }

    private func linkResultsChanged(_ endpoints: [NWEndpoint], secret: Data) {
        linkSecret = secret
        var present: Set<Device.ID> = []
        for endpoint in endpoints {
            guard let name = Self.serviceName(endpoint) else { continue }
            let id = "wifi:\(name)"
            present.insert(id)
            linkEndpoints[id] = endpoint
            if linkClients[id] == nil {
                Task { await connectWireless(id) }
            }
        }
        for id in Array(linkEndpoints.keys) where !present.contains(id) {
            if id == selectedDeviceID {
                // Keep the list while the phone is away (screen locked); it usually comes back.
                markDisconnected(id)
            } else {
                if let client = linkClients.removeValue(forKey: id) { Task { await client.close() } }
                removeDevice(id)
            }
        }
        if present.isEmpty { wirelessHint = nil }
    }

    /// Connects (or reconnects) to a phone's last known endpoint.
    @discardableResult
    private func connectWireless(_ id: Device.ID) async -> Bool {
        if linkClients[id] != nil { return true }
        guard let endpoint = linkEndpoints[id], let secret = linkSecret, !linkConnecting.contains(id) else { return false }
        linkConnecting.insert(id)
        defer { linkConnecting.remove(id) }
        do {
            let client = try await LinkClient.connect(to: endpoint, secret: secret, clientName: Host.current().localizedName ?? "Mac")
            linkClients[id] = client
            wirelessHint = nil
            if !devices.contains(where: { $0.id == id }) {
                devices.append(Device(id: id, name: client.deviceName, systemImage: "iphone.radiowaves.left.and.right", isWireless: true))
            }
            if selectedDeviceID == nil {
                select(id)
            } else if selectedDeviceID == id, state == .reconnecting {
                if items.isEmpty { loadWireless(from: client, deviceID: id) } else { state = .ready }
            }
            return true
        } catch {
            if !devices.contains(where: { $0.id == id }) {
                wirelessHint = "An iPhone nearby has RouteFM open but uses a different Apple Account, so it can’t connect over Wi‑Fi. Connect it with a cable instead."
            }
            return false
        }
    }

    /// A request to the phone failed: drop the connection and wait for it to come back.
    private func connectionFailed(_ id: Device.ID, _ error: Error) {
        guard !(error is CancellationError), !(error is LinkError) || (error as? LinkError) == .closed else { return }
        markDisconnected(id)
    }

    private func markDisconnected(_ id: Device.ID) {
        if let client = linkClients.removeValue(forKey: id) { Task { await client.close() } }
        guard selectedDeviceID == id, state != .reconnecting else { return }
        state = .reconnecting
        Task {
            // Give up after five minutes away.
            if await !waitForReconnection(id, timeout: .seconds(300)), selectedDeviceID == id, linkClients[id] == nil {
                removeDevice(id)
            }
        }
    }

    /// Retries the connection every few seconds until it works or `timeout` passes.
    func waitForReconnection(_ id: Device.ID, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline, !Task.isCancelled {
            if await connectWireless(id) { return true }
            try? await Task.sleep(for: .seconds(3))
        }
        return linkClients[id] != nil
    }

    private func loadWireless(from client: LinkClient, deviceID: Device.ID) {
        state = .loading(percent: 0)
        Task {
            do {
                let linkItems = try await client.mediaItems()
                guard selectedDeviceID == deviceID else { return }
                var map: [DeviceMediaItem.ID: (device: Device.ID, id: String)] = [:]
                items = linkItems.map { item in
                    let id = "\(deviceID)/\(item.id)"
                    map[id] = (deviceID, item.id)
                    return DeviceMediaItem(
                        id: id,
                        name: item.name,
                        contentType: item.typeIdentifier.flatMap(UTType.init),
                        size: item.size ?? 0,
                        creationDate: item.creationDate,
                        duration: item.duration,
                        pixelWidth: item.pixelWidth,
                        pixelHeight: item.pixelHeight
                    )
                }.newestFirst()
                self.linkItems = map
                state = .ready
            } catch {
                guard selectedDeviceID == deviceID else { return }
                connectionFailed(deviceID, error)
                if state != .reconnecting { state = .failed(error.localizedDescription) }
            }
        }
    }

    private static func serviceName(_ endpoint: NWEndpoint) -> String? {
        if case .service(let name, _, _, _) = endpoint { name } else { nil }
    }
}
#else
extension PhoneBrowser {
    /// Wi‑Fi phones are only browsed from the Mac.
    fileprivate func connectionFailed(_ id: Device.ID, _ error: Error) {}
}
#endif

/// Receives ImageCaptureCore callbacks (which may arrive on any thread) and forwards them to the main actor.
private final class Delegate: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate, @unchecked Sendable {
    /// Only read on the main thread.
    weak var owner: PhoneBrowser?

    private struct Box<T>: @unchecked Sendable { let value: T }

    private func onMain<T>(_ value: T, _ body: @escaping @MainActor (PhoneBrowser, T) -> Void) {
        let box = Box(value: value)
        let run = { @Sendable in
            MainActor.assumeIsolated {
                if let owner = self.owner { body(owner, box.value) }
            }
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.async(execute: run) }
    }

    // ICDeviceBrowserDelegate
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        onMain(device) { $0.deviceAdded($1) }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        onMain(device) { $0.deviceRemoved($1) }
    }

    // ICDeviceDelegate
    func didRemove(_ device: ICDevice) {
        onMain(device) { $0.deviceRemoved($1) }
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        onMain((device, error)) { $0.sessionOpened($1.0, error: $1.1) }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    // ICCameraDeviceDelegate
    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        onMain(camera) { $0.catalogDidChange($1) }
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        onMain(camera) { $0.catalogDidChange($1) }
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        onMain(device) { $0.catalogDidChange($1, isComplete: true) }
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        onMain(device) { owner, device in
            if let camera = device as? ICCameraDevice { owner.catalogDidChange(camera) }
        }
    }

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        onMain(device) { owner, device in
            if let camera = device as? ICCameraDevice { owner.catalogDidChange(camera) }
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
}
