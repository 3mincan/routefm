import AppKit
import SwiftUI

/// Reports whether the window this view sits in is in full screen, and follows it as the user
/// enters or leaves full screen. Use as `.background(FullScreenObserver(isFullScreen: $flag))`.
struct FullScreenObserver: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = { value in
            if isFullScreen != value { isFullScreen = value }
        }
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onChange = { value in
            if isFullScreen != value { isFullScreen = value }
        }
    }

    final class ObserverView: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
            report()
        }

        private func report() {
            let value = window?.styleMask.contains(.fullScreen) ?? false
            // Not during the view update that moved this view into the window.
            DispatchQueue.main.async { [onChange] in onChange(value) }
        }
    }
}

/// Title and icon when `showsTitle`, otherwise only the icon (the title still names it for VoiceOver).
struct TitleWhenLabelStyle: LabelStyle {
    let showsTitle: Bool

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if showsTitle {
            TitleAndIconLabelStyle().makeBody(configuration: configuration)
        } else {
            IconOnlyLabelStyle().makeBody(configuration: configuration)
        }
    }
}
