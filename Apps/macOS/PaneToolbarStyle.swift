import SwiftUI

/// Shared look of the toolbars inside panes: bold, slightly larger icons that stand out.
struct PaneToolbarStyle: ViewModifier {
    @Environment(\.themePalette) private var palette

    func body(content: Content) -> some View {
        content
            .font(.system(size: 15, weight: .semibold))
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .toggleStyle(.button)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(palette?.chrome.color ?? .clear)
    }
}

extension View {
    func paneToolbarStyle() -> some View {
        modifier(PaneToolbarStyle())
    }
}
