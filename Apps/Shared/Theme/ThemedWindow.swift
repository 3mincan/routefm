import SwiftUI

/// Applies the theme chosen in Settings to a window: light or dark, accent, text and background colours,
/// and `themePalette` for the AppKit views (file lists, terminal) that colour themselves.
struct ThemedWindow: ViewModifier {
    @AppStorage(SettingsKey.theme) private var theme = AppTheme.system

    func body(content: Content) -> some View {
        let palette = theme.palette
        content
            .environment(\.themePalette, palette)
            .preferredColorScheme(theme.colorScheme)
            .tint(palette?.accent.color)
            .foregroundStyle(palette.map { AnyShapeStyle($0.text.color) } ?? AnyShapeStyle(.primary))
            .background(palette?.background.color ?? .clear)
    }
}

extension View {
    func themedWindow() -> some View {
        modifier(ThemedWindow())
    }
}
