import LinkCore
import SwiftUI
import UIKit

/// A black screen at minimum brightness that keeps RouteFM in the foreground, so the Mac stays connected.
struct DimScreenView: View {
    let transfer: LinkServer.Transfer?
    @Environment(\.dismiss) private var dismiss
    @State private var savedBrightness: CGFloat?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 8) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.largeTitle)
                    .accessibilityHidden(true)
                Text("Sharing with your Mac")
                if let transfer {
                    transfer.statusText
                        .monospacedDigit()
                }
                Text("Tap to wake")
                    .font(.caption)
            }
            .foregroundStyle(.white.opacity(0.35))
        }
        .contentShape(.rect)
        .onTapGesture { dismiss() }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Sharing with your Mac. Double-tap to wake the screen.")
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            guard let screen else { return }
            savedBrightness = screen.brightness
            screen.brightness = 0
        }
        .onDisappear {
            if let savedBrightness { screen?.brightness = savedBrightness }
        }
    }

    private var screen: UIScreen? {
        (UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene)?.screen
    }
}

extension LinkServer.Transfer {
    /// "Sending 3 of 10" or "Receiving 3 of 10".
    var statusText: Text {
        isReceiving ? Text("Receiving \(sent) of \(total)") : Text("Sending \(sent) of \(total)")
    }
}
