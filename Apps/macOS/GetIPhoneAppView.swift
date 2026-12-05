import CoreImage.CIFilterBuiltins
import SwiftUI

/// Shown in the Phone pane until a phone connects: wireless access needs RouteFM on the iPhone,
/// which is only on the iOS App Store (the Mac app is distributed outside it). A QR code lets the
/// user open the listing straight from the iPhone's camera.
struct GetIPhoneAppView: View {
    /// The iOS listing (same app record as the store's universal purchase).
    static let appStoreURL = URL(string: "https://apps.apple.com/app/id6821637710")!

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            if let qrCode = Self.qrCode {
                Image(nsImage: qrCode)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .padding(6)
                    .background(.white, in: .rect(cornerRadius: 8))
                    .accessibilityLabel("QR code for RouteFM on the App Store")
            }
            VStack(alignment: .leading, spacing: 8) {
                Label("Get RouteFM for iPhone", systemImage: "iphone.gen3")
                    .font(.headline)
                Text("To browse your iPhone without a cable, install RouteFM on it from the App Store and sign in with the same Apple Account. Scan the code with your iPhone’s camera.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: Self.appStoreURL) {
                    Label("View in App Store", systemImage: "arrow.up.forward.app")
                }
            }
            .frame(maxWidth: 320, alignment: .leading)
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }

    private static let qrCode: NSImage? = {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(appStoreURL.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: output.extent.size)
    }()
}
