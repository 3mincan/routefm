import AppKit

/// Draws the selection in the accent color whether or not the list has keyboard focus,
/// so both panes show their selection the same way. Themes supply their own selection color.
final class FileTableRowView: NSTableRowView {
    /// `nil`: the system accent color.
    var selectionColor: NSColor?
    /// A theme's alternate-row stripe, drawn inset like the selection.
    var stripeColor: NSColor?

    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard let stripeColor else { return super.drawBackground(in: dirtyRect) }
        stripeColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 5, yRadius: 5).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard let selectionColor else { return super.drawSelection(in: dirtyRect) }
        selectionColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
}

/// A list cell whose text switches to the theme's selection-text color on a selected row.
final class FileCellView: NSTableCellView {
    private var normalColor: NSColor = .labelColor
    private var selectedColor: NSColor?

    func setColors(normal: NSColor, selected: NSColor?) {
        normalColor = normal
        selectedColor = selected
        updateTextColor()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColor() }
    }

    private func updateTextColor() {
        // System colors (no theme) adapt to the selection by themselves.
        textField?.textColor = backgroundStyle == .emphasized ? selectedColor ?? normalColor : normalColor
    }
}
