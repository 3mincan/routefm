import SwiftUI

/// The app's colour themes. `system` follows macOS (light or dark, the user's accent colour); the others
/// are RouteFM's own palettes, inspired by themes people know from editors and terminals.
enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark, sepia, midnight, fjord, nocturne, ember, solarLight, solarDark
    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        case .sepia: "Sepia"
        case .midnight: "Midnight"
        case .fjord: "Fjord"
        case .nocturne: "Nocturne"
        case .ember: "Ember"
        case .solarLight: "Solar Light"
        case .solarDark: "Solar Dark"
        }
    }

    var colorScheme: ColorScheme? {
        palette.map { $0.isDark ? .dark : .light }
    }

    /// `nil` for `system`: the standard macOS colours.
    var palette: ThemePalette? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        case .sepia: .sepia
        case .midnight: .midnight
        case .fjord: .fjord
        case .nocturne: .nocturne
        case .ember: .ember
        case .solarLight: .solarLight
        case .solarDark: .solarDark
        }
    }
}

/// An sRGB colour written as `0xRRGGBB`.
struct ThemeColor: Hashable, Sendable {
    let hex: UInt32

    init(_ hex: UInt32) { self.hex = hex }

    var red: Double { Double((hex >> 16) & 0xFF) / 255 }
    var green: Double { Double((hex >> 8) & 0xFF) / 255 }
    var blue: Double { Double(hex & 0xFF) / 255 }
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

/// Colours of one theme: the window chrome, file lists, selection and the terminal's 16 ANSI colours.
struct ThemePalette: Hashable, Sendable {
    var isDark: Bool
    /// File lists, terminal and preview.
    var background: ThemeColor
    var alternateRow: ThemeColor
    /// Pane tab bars and toolbars.
    var chrome: ThemeColor
    var text: ThemeColor
    var secondaryText: ThemeColor
    /// Selection, the active pane and controls.
    var accent: ThemeColor
    /// Text on the accent colour.
    var selectionText: ThemeColor
    /// Black, red, green, yellow, blue, magenta, cyan, white, then their bright versions.
    var ansi: [ThemeColor]
}

extension EnvironmentValues {
    /// The current theme's colours; `nil` for the System theme.
    @Entry var themePalette: ThemePalette?
}

private func colors(_ hexes: [UInt32]) -> [ThemeColor] { hexes.map(ThemeColor.init) }

extension ThemePalette {
    /// Clean white with RouteFM indigo.
    static let light = ThemePalette(
        isDark: false,
        background: .init(0xFFFFFF), alternateRow: .init(0xF6F7FB), chrome: .init(0xEFF0F6),
        text: .init(0x1D1D1F), secondaryText: .init(0x6B6B76), accent: .init(0x4A57F0), selectionText: .init(0xFFFFFF),
        ansi: colors([0x1D1D1F, 0xC9302C, 0x2E8B3D, 0xA87400, 0x3A55D9, 0xA23DB8, 0x1F8A9E, 0xBFBFC6,
                      0x6E6E78, 0xE5484D, 0x3DA34E, 0xC99A06, 0x5564FF, 0xC25BD6, 0x2AA3B8, 0xF5F5F7])
    )

    /// Soft graphite, never pure black.
    static let dark = ThemePalette(
        isDark: true,
        background: .init(0x1C1C21), alternateRow: .init(0x222228), chrome: .init(0x16161A),
        text: .init(0xE8E8ED), secondaryText: .init(0x9A9AA5), accent: .init(0x6C78FF), selectionText: .init(0xFFFFFF),
        ansi: colors([0x2A2A31, 0xFF6B6B, 0x7BD88F, 0xFFD866, 0x7A8BFF, 0xD38CFF, 0x6CD4E0, 0xD0D0D8,
                      0x5C5C68, 0xFF8A8A, 0x9BE5A9, 0xFFE38F, 0x9AA6FF, 0xE2ABFF, 0x95E3EC, 0xFFFFFF])
    )

    /// Warm paper and ink, easy on the eyes for long sessions.
    static let sepia = ThemePalette(
        isDark: false,
        background: .init(0xF6EEDC), alternateRow: .init(0xF0E6D0), chrome: .init(0xE9DDC3),
        text: .init(0x3B2F22), secondaryText: .init(0x7D6A54), accent: .init(0xA85A22), selectionText: .init(0xFFF8EC),
        ansi: colors([0x3B2F22, 0xA8402C, 0x5E7D2E, 0x9A6A12, 0x3C6890, 0x8C4A78, 0x3B7D74, 0xD8CBB0,
                      0x85715A, 0xC45A3F, 0x789A3C, 0xB98A2A, 0x5585B0, 0xA8638F, 0x4F9A90, 0xFBF5E8])
    )

    /// RouteFM's own: the icon's indigo night with the amber route as accent.
    static let midnight = ThemePalette(
        isDark: true,
        background: .init(0x131442), alternateRow: .init(0x18194C), chrome: .init(0x0E0F35),
        text: .init(0xECEBFF), secondaryText: .init(0xA3A4DA), accent: .init(0xFFB340), selectionText: .init(0x1B1C5E),
        ansi: colors([0x1B1C5E, 0xFF6E7A, 0x6EE7B7, 0xFFB340, 0x8E99FF, 0xD59BFF, 0x67D8F0, 0xD8D8F5,
                      0x4A4C9A, 0xFF96A0, 0x9AF0CD, 0xFFCB7A, 0xB1B9FF, 0xE4BEFF, 0x96E6F7, 0xFFFFFF])
    )

    /// Arctic blue-grey (after Nord).
    static let fjord = ThemePalette(
        isDark: true,
        background: .init(0x2E3440), alternateRow: .init(0x323846), chrome: .init(0x272C36),
        text: .init(0xECEFF4), secondaryText: .init(0xA3ABBA), accent: .init(0x88C0D0), selectionText: .init(0x2E3440),
        ansi: colors([0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
                      0x4C566A, 0xD0737C, 0xB4CF9D, 0xF0D59C, 0x92B2D2, 0xC59FBE, 0x8FBCBB, 0xECEFF4])
    )

    /// Deep violet with neon accents (after Dracula).
    static let nocturne = ThemePalette(
        isDark: true,
        background: .init(0x22212C), alternateRow: .init(0x282735), chrome: .init(0x1B1A23),
        text: .init(0xF8F8F2), secondaryText: .init(0xA29EC0), accent: .init(0xBD93F9), selectionText: .init(0x22212C),
        ansi: colors([0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
                      0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF])
    )

    /// Retro, warm and earthy (after Gruvbox).
    static let ember = ThemePalette(
        isDark: true,
        background: .init(0x282828), alternateRow: .init(0x2E2C2B), chrome: .init(0x1F1E1D),
        text: .init(0xEBDBB2), secondaryText: .init(0xA89984), accent: .init(0xFE8019), selectionText: .init(0x282828),
        ansi: colors([0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
                      0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2])
    )

    private static let solarANSI = colors([0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
                                           0x586E75, 0xCB4B16, 0x9DB51A, 0xCB9B1A, 0x4BA3E3, 0x6C71C4, 0x48BDB3, 0xFDF6E3])

    /// Precise, low-contrast cream (after Solarized Light).
    static let solarLight = ThemePalette(
        isDark: false,
        background: .init(0xFDF6E3), alternateRow: .init(0xF6EFDB), chrome: .init(0xEEE8D5),
        text: .init(0x3D4F56), secondaryText: .init(0x7D8C8E), accent: .init(0x268BD2), selectionText: .init(0xFDF6E3),
        ansi: solarANSI
    )

    /// Precise, low-contrast teal night (after Solarized Dark).
    static let solarDark = ThemePalette(
        isDark: true,
        background: .init(0x002B36), alternateRow: .init(0x03313D), chrome: .init(0x00232C),
        text: .init(0xC9D4D5), secondaryText: .init(0x839496), accent: .init(0x2AA198), selectionText: .init(0x002B36),
        ansi: solarANSI
    )
}
