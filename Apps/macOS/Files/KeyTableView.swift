import AppKit

/// An `NSTableView` that reports when it holds keyboard focus in the key window, which is when the
/// Finder shortcuts (⌘⌫, Return, Space, …) should act on it. Losing either — a text field, a sheet,
/// Settings — reports `false`, so those keys go back to whatever has focus.
final class KeyTableView: NSTableView {
    var onKeyFocusChange: (Bool) -> Void = { _ in }
    /// Keys the menu bar didn't handle (e.g. in the Remote pane): return `true` when handled.
    var onKeyCommand: (FileTableKeyCommand) -> Bool = { _ in false }
    private var observers: [NSObjectProtocol] = []

    private var hasKeyFocus: Bool {
        guard let window else { return false }
        return window.isKeyWindow && window.firstResponder === self
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { report() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onKeyFocusChange(false) }
        return resigned
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            })
        }
    }

    private func report() {
        onKeyFocusChange(hasKeyFocus)
    }

    override func keyDown(with event: NSEvent) {
        // Arrow keys also carry .function/.numericPad; compare only the real modifiers.
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad])
        let command: FileTableKeyCommand? = switch (event.keyCode, modifiers) {
        case (36, []), (76, []): .rename          // Return, Enter
        case (51, .command): .delete              // ⌘⌫
        case (125, .command): .open               // ⌘↓
        case (126, .command): .enclosingFolder    // ⌘↑
        default: nil
        }
        if let command, onKeyCommand(command) { return }
        super.keyDown(with: event)
    }

    /// Right-clicking an unselected row selects it first, like Finder.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return super.menu(for: event)
    }
}
