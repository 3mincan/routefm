import AppKit
import SwiftTerm

extension ThemeColor {
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    /// SwiftTerm's 16-bit colour.
    var terminalColor: SwiftTerm.Color {
        SwiftTerm.Color(red: UInt16(red * 65535), green: UInt16(green * 65535), blue: UInt16(blue * 65535))
    }
}
