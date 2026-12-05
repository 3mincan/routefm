import LinkCore
import SwiftUI
import UIKit

/// Lets RouteFM on a Mac (same Apple Account) browse and copy this device's photos over Wi‑Fi.
struct MacAccessView: View {
    @Environment(AppModel.self) private var model
    @State private var message: String?
    @State private var isWorking = false
    @State private var isDimmed = false

    var body: some View {
        Form {
            Section {
                Toggle("Wireless Access from Mac", isOn: Binding(get: { model.isSharingWithMac }, set: setSharing))
                    .disabled(isWorking)
            } footer: {
                Text("While RouteFM is open here, RouteFM on your Mac can browse and copy your photos and videos. Only Macs signed into your Apple Account can connect; others need a cable.")
            }
            if model.isSharingWithMac {
                Section {
                    switch model.macLink.state {
                    case .stopped, .advertising:
                        Label("Waiting for your Mac…", systemImage: "antenna.radiowaves.left.and.right")
                    case .connected(let clientName):
                        Label("Connected to \(clientName)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .failed(let error):
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                    if let transfer = model.macLink.transfer {
                        ProgressView(value: Double(transfer.sent), total: Double(max(transfer.total, 1))) {
                            Text("Sending \(transfer.sent) of \(transfer.total)")
                        }
                    }
                    Button("Dim Screen", systemImage: "moon") { isDimmed = true }
                } header: {
                    Text("Status")
                } footer: {
                    Text("Copies the Mac starts keep going if you lock the iPhone. To keep browsing from the Mac, use Dim Screen instead of locking: iOS pauses sharing about 30 seconds after the screen locks.")
                }
            }
            if let message {
                Section {
                    Label(message, systemImage: "info.circle")
                }
            }
        }
        .navigationTitle("Mac Access")
        .fullScreenCover(isPresented: $isDimmed) {
            DimScreenView(transfer: model.macLink.transfer)
        }
        .onChange(of: model.isSharingWithMac, initial: true) { _, sharing in
            // Keep the screen awake while the Mac may be copying.
            UIApplication.shared.isIdleTimerDisabled = sharing
        }
        .onReceive(NotificationCenter.default.publisher(for: LinkPairing.didChangeNotification)) { _ in
            // The pairing secret just arrived from the Mac: retry if the user was waiting on it.
            if message != nil, !model.isSharingWithMac { setSharing(true) }
        }
    }

    private func setSharing(_ enabled: Bool) {
        isWorking = true
        Task {
            message = await model.setSharingWithMac(enabled, deviceName: UIDevice.current.name)
            isWorking = false
        }
    }
}
