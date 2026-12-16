import DeviceCore
import SwiftUI

/// Small window showing a copy to or from the phone while it runs; opens and closes with `PhoneBrowser.transfer`.
struct PhoneTransferWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow

    static let id = "phone-transfer"

    var body: some View {
        Group {
            if let transfer = model.phone.transfer {
                content(transfer)
            } else {
                // Restored or left open after the copy ended.
                Color.clear.frame(width: 1, height: 1)
                    .onAppear { dismissWindow(id: Self.id) }
            }
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func content(_ transfer: PhoneBrowser.Transfer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: transfer.isToPhone ? "photo.badge.plus" : "iphone.and.arrow.forward")
                    .font(.title)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if transfer.isToPhone {
                            Text("Copying to \(transfer.deviceName)")
                        } else {
                            Text("Copying from \(transfer.deviceName)")
                        }
                    }
                    .font(.headline)
                    Group {
                        if let folder = transfer.destinationName {
                            Text("To “\(folder)”")
                        } else {
                            Text("To Photos")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            ProgressView(value: transfer.fractionCompleted)
            HStack {
                Text(status(transfer))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(transfer.isWaitingForDevice ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                Spacer()
                Text("\(min(transfer.completed + 1, transfer.total)) of \(transfer.total)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.phone.cancelTransfer() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(transfer.isCancelling)
            }
        }
        .padding(16)
    }

    private func status(_ transfer: PhoneBrowser.Transfer) -> String {
        if transfer.isCancelling { return String(localized: "Cancelling…") }
        if transfer.isWaitingForDevice { return String(localized: "Waiting for the iPhone… Open RouteFM on it to continue.") }
        guard let name = transfer.currentName else { return String(localized: "Preparing…") }
        guard let bytes = transfer.currentBytes, bytes.size > 0 else { return name }
        let received = bytes.received.formatted(.byteCount(style: .file))
        let size = bytes.size.formatted(.byteCount(style: .file))
        return String(localized: "\(name) — \(received) of \(size)")
    }
}
