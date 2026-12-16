import DeviceCore
import SwiftUI
import UniformTypeIdentifiers

/// Photos and videos on a connected iPhone, iPad or camera, with preview and copy to the other pane.
struct PhonePaneView: View {
    @Environment(AppModel.self) private var model
    @Bindable var pane: PaneModel
    /// The other pane's folder; selected items are copied here.
    let destination: PanelModel
    /// The files selected in the other pane, for "Add to Photos".
    let filesToSend: [URL]
    @State private var selection: Set<DeviceMediaItem.ID> = []
    @State private var copyError: String?
    @State private var openError: String?
    @State private var sendError: String?

    private var phone: PhoneBrowser { model.phone }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
            if pane.isAICommandVisible, !phone.items.isEmpty {
                Divider()
                PhoneAICommandBar(pane: pane, phone: phone, selection: $selection, destination: destination)
            }
        }
        .onAppear { phone.start() }
        .task {
            // Photos taken or deleted on a Wi‑Fi phone show up within a few seconds.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await phone.refreshIfChanged()
            }
        }
        .alert("Copy Failed", isPresented: Binding(get: { copyError != nil }, set: { if !$0 { copyError = nil } })) {
        } message: {
            Text(copyError ?? "")
        }
        .alert("Cannot Add to Photos", isPresented: Binding(get: { sendError != nil }, set: { if !$0 { sendError = nil } })) {
        } message: {
            Text(sendError ?? "")
        }
        .alert("Cannot Open File", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
        } message: {
            Text(openError ?? "")
        }
    }

    private var toolbar: some View {
        HStack {
            if phone.devices.count > 1 {
                Picker("Device", selection: Binding(get: { phone.selectedDeviceID ?? "" }, set: { phone.select($0) })) {
                    ForEach(phone.devices) { device in
                        Label(device.name, systemImage: device.systemImage).tag(device.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
            } else if let device = phone.devices.first {
                Label(device.name, systemImage: device.systemImage)
                    .labelStyle(.titleAndIcon)
                    .font(.callout.weight(.semibold))
            }
            if let device = phone.devices.first(where: { $0.id == phone.selectedDeviceID }), device.isWireless {
                Text("Wi‑Fi")
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.tint.opacity(0.15), in: .capsule)
                    .help("Connected wirelessly to RouteFM on this phone (same Apple Account)")
            }
            if case .ready = phone.state {
                Text("\(phone.items.count) items")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if phone.state == .ready || phone.state == .reconnecting {
                Button("Refresh", systemImage: "arrow.clockwise") { phone.refresh() }
                    .labelStyle(.iconOnly)
                    .help("Read the list from the phone again (⌘R)")
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(phone.state != .ready)
            }
            if phone.state == .ready || phone.state == .reconnecting {
                let media = filesToSend.filter(PhoneBrowser.canSendToPhotos)
                Button("Add to Photos", systemImage: "photo.badge.plus") { send(media) }
                    .labelStyle(.titleAndIcon)
                    .font(.callout.weight(.semibold))
                    .disabled(!phone.canSendToPhotos || media.isEmpty || phone.transfer != nil)
                    .help(phone.canSendToPhotos
                        ? String(localized: "Copy the photos and videos selected in the other pane to this phone’s Photos library, or drop them on the list")
                        : String(localized: "Needs the latest RouteFM on the iPhone, connected over Wi‑Fi"))
            }
            Button("Copy to \(destination.directory?.lastPathComponent ?? "Other Pane")", systemImage: "square.and.arrow.down.on.square") {
                copy(selection)
            }
            .labelStyle(.titleAndIcon)
            .font(.callout.weight(.semibold))
            .disabled(selection.isEmpty || destination.directory == nil || phone.transfer != nil)
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            Toggle("Preview", systemImage: "sidebar.right", isOn: $pane.isPreviewVisible)
                .toggleStyle(.button)
        }
        .paneToolbarStyle()
    }

    @ViewBuilder
    private var noDeviceCards: some View {
        GetIPhoneAppView()
        VStack(alignment: .leading, spacing: 10) {
            Text("What Wireless Access Needs")
                .font(.headline)
            WirelessRequirementsView()
        }
        .frame(maxWidth: 360, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }

    @ViewBuilder
    private var content: some View {
        switch phone.state {
        case .noDevice:
            ContentUnavailableView {
                Label("No Phone Connected", systemImage: "iphone.slash")
            } description: {
                Text(phone.wirelessHint ?? "Connect an iPhone or iPad with a cable, unlock it and tap “Trust” if asked.\n\nOr, without a cable: open RouteFM on an iPhone signed into your Apple Account and turn on Mac Access.")
            } actions: {
                // Side by side in a wide pane, stacked in a narrow one.
                ViewThatFits {
                    HStack(alignment: .top, spacing: 12) { noDeviceCards }
                    VStack(spacing: 12) { noDeviceCards }
                }
            }
        case .connecting:
            ProgressView("Connecting…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .locked:
            ContentUnavailableView {
                Label("Unlock Your Device", systemImage: "lock.iphone")
            } description: {
                Text("Unlock it and tap “Trust This Computer” to see its photos and videos.")
            }
        case .failed(let message):
            ContentUnavailableView("Cannot Open Device", systemImage: "exclamationmark.triangle", description: Text(message))
        case .loading, .ready, .reconnecting:
            ResizableSplit(
                fraction: $pane.previewSplit,
                showsTrailing: pane.isPreviewVisible,
                defaultFraction: PaneModel.defaultPreviewSplit
            ) {
                PhoneMediaList(
                    phone: phone,
                    selection: $selection,
                    destinationName: destination.directory?.lastPathComponent,
                    onCopy: copy,
                    onOpen: open,
                    onQuickLook: quickLook
                )
                    .dropDestination(for: URL.self) { urls, _ in
                        return drop(urls)
                    }
                    .overlay(alignment: .bottom) {
                        if phone.state == .reconnecting {
                            Label("Waiting for the iPhone… Open RouteFM on it to continue.", systemImage: "antenna.radiowaves.left.and.right")
                                .padding(8)
                                .background(.regularMaterial, in: .rect(cornerRadius: 8))
                                .padding()
                        } else if case .loading(let percent) = phone.state {
                            ProgressView("Reading library… \(percent)%", value: Double(percent), total: 100)
                                .padding(8)
                                .background(.regularMaterial, in: .rect(cornerRadius: 8))
                                .padding()
                        }
                    }
            } trailing: {
                PhonePreviewView(phone: phone, item: focusedItem)
            }
        }
    }

    private var focusedItem: DeviceMediaItem? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return phone.items.first { $0.id == id }
    }

    private func copy(_ selected: Set<DeviceMediaItem.ID>) {
        guard let directory = destination.directory, phone.transfer == nil else { return }
        let ids = phone.items.map(\.id).filter(selected.contains)
        guard !ids.isEmpty else { return }
        Task {
            defer { destination.reload() }
            do {
                try await phone.copy(ids, to: directory)
            } catch {
                copyError = error.localizedDescription
            }
        }
    }

    private func send(_ files: [URL]) {
        guard !files.isEmpty, phone.transfer == nil else { return }
        Task {
            do {
                try await phone.sendToPhotos(files)
            } catch {
                sendError = error.localizedDescription
            }
        }
    }

    /// Files dropped from the Mac go to the phone's Photos library; the phone's own rows (dragged
    /// back onto the list) are ignored.
    private func drop(_ urls: [URL]) -> Bool {
        let previews = URL.cachesDirectory.appending(path: "DevicePreview").path(percentEncoded: false)
        let files = urls.filter { $0.isFileURL && !$0.path(percentEncoded: false).hasPrefix(previews) }
        guard !files.isEmpty else { return false }
        guard phone.canSendToPhotos else {
            sendError = String(localized: "Needs the latest RouteFM on the iPhone, connected over Wi‑Fi")
            return false
        }
        let media = files.filter(PhoneBrowser.canSendToPhotos)
        guard !media.isEmpty else {
            sendError = String(localized: "Only photos and videos can be added to Photos.")
            return false
        }
        guard phone.transfer == nil else { return false }
        send(media)
        return true
    }

    /// Opens the items in their default apps (from the preview cache, so a second open is instant).
    private func open(_ selected: Set<DeviceMediaItem.ID>) {
        let items = phone.items.filter { selected.contains($0.id) }
        Task {
            for item in items {
                do {
                    NSWorkspace.shared.open(try await phone.previewFile(for: item))
                } catch {
                    openError = error.localizedDescription
                    return
                }
            }
        }
    }

    private func quickLook(_ id: DeviceMediaItem.ID) {
        selection = [id]
        pane.isPreviewVisible = true
    }
}

private struct PhoneMediaList: View {
    let phone: PhoneBrowser
    @Binding var selection: Set<DeviceMediaItem.ID>
    let destinationName: String?
    let onCopy: (Set<DeviceMediaItem.ID>) -> Void
    let onOpen: (Set<DeviceMediaItem.ID>) -> Void
    let onQuickLook: (DeviceMediaItem.ID) -> Void

    var body: some View {
        Table(of: DeviceMediaItem.self, selection: $selection) {
            TableColumn("Name") { item in
                HStack {
                    PhoneThumbnail(phone: phone, item: item)
                        .frame(width: 22, height: 22)
                    Text(item.name)
                }
            }
            TableColumn("Kind") { item in
                Text(item.kindDescription).foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 70)
            TableColumn("Size") { item in
                Text(item.size > 0 ? item.size.formatted(.byteCount(style: .file)) : "—").monospacedDigit()
            }
            .width(min: 60, ideal: 80)
            TableColumn("Date") { item in
                Text(item.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "—")
            }
            .width(min: 100, ideal: 150)
        } rows: {
            ForEach(phone.items) { item in
                TableRow(item)
                    .itemProvider { dragProvider(for: item) }
            }
        }
        .contextMenu(forSelectionType: DeviceMediaItem.ID.self) { ids in
            if !ids.isEmpty {
                Button("Open", systemImage: "arrow.up.forward.app") { onOpen(ids) }
                if ids.count == 1, let id = ids.first {
                    Button("Quick Look", systemImage: "eye") { onQuickLook(id) }
                }
                Divider()
                Button("Copy to \(destinationName ?? String(localized: "Other Pane"))", systemImage: "square.and.arrow.down.on.square") {
                    onCopy(ids)
                }
                .disabled(destinationName == nil)
            }
        } primaryAction: { ids in
            onOpen(ids)
        }
    }

    /// Dragging a row out promises the original file: it's fetched from the phone (or the preview cache)
    /// when dropped on a pane, Finder or another app.
    private func dragProvider(for item: DeviceMediaItem) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = item.name
        let phone = phone
        let type = item.contentType ?? .data
        provider.registerFileRepresentation(for: type, visibility: .all) { completion in
            // The provider calls this once, from any thread; it accepts the result on any thread.
            nonisolated(unsafe) let completion = completion
            Task { @MainActor in
                do {
                    completion(try await phone.previewFile(for: item), false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }
}

private struct PhonePreviewView: View {
    let phone: PhoneBrowser
    let item: DeviceMediaItem?
    @State private var file: Result<URL, Error>?

    var body: some View {
        Group {
            if let item {
                VStack(spacing: 0) {
                    switch file {
                    case .success(let url):
                        QuickLookView(url: url)
                    case .failure(let error):
                        ContentUnavailableView("No Preview", systemImage: "exclamationmark.triangle", description: Text(error.localizedDescription))
                    case nil:
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.headline).lineLimit(2)
                        Text(item.detailDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
            } else {
                ContentUnavailableView("No Preview", systemImage: "eye.slash", description: Text("Select a photo or video to preview it."))
            }
        }
        .task(id: item?.id) {
            file = nil
            guard let item else { return }
            do {
                file = .success(try await phone.previewFile(for: item))
            } catch {
                file = .failure(error)
            }
        }
    }
}

private extension DeviceMediaItem {
    var kindDescription: String {
        switch kind {
        case .photo: "Photo"
        case .video: "Video"
        case .other: contentType?.localizedDescription ?? "File"
        }
    }

    var detailDescription: String {
        var parts = size > 0 ? [size.formatted(.byteCount(style: .file))] : []
        if pixelWidth > 0 { parts.append("\(pixelWidth)×\(pixelHeight)") }
        if let duration { parts.append(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond))) }
        if let creationDate { parts.append(creationDate.formatted(date: .abbreviated, time: .shortened)) }
        return parts.joined(separator: " · ")
    }
}
