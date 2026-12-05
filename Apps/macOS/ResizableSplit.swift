import SwiftUI

/// A horizontal split with a thick, easy-to-grab divider (replaces `HSplitView`, whose 1pt divider
/// is hard to hit and which squeezes the existing side when the trailing one appears).
/// Double-click the divider to restore the default ratio.
struct ResizableSplit<Leading: View, Trailing: View>: View {
    @Binding var fraction: Double
    var showsTrailing = true
    var defaultFraction = 0.5
    var minLeading: CGFloat = 240
    var minTrailing: CGFloat = 200
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    @State private var width: CGFloat = 0
    @State private var dragStart: Double?

    private static var handleWidth: CGFloat { 8 }

    private var layout: SplitLayout {
        SplitLayout(fraction: fraction, handleWidth: Self.handleWidth, minLeading: minLeading, minTrailing: minTrailing)
    }

    var body: some View {
        // `leading` stays the first child either way, so it keeps its identity (and scroll position).
        layout {
            leading
            if showsTrailing {
                SplitHandle(isDragging: dragStart != nil)
                    .gesture(drag)
                    .onTapGesture(count: 2) { fraction = defaultFraction }
                    .accessibilityElement()
                    .accessibilityLabel("Divider")
                    .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: setFraction(fraction + 0.05)
                        case .decrement: setFraction(fraction - 0.05)
                        @unknown default: break
                        }
                    }
                trailing
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? layout.leadingWidth(total: width) / max(width - Self.handleWidth, 1)
                dragStart = start
                setFraction(start + value.translation.width / max(width - Self.handleWidth, 1))
            }
            .onEnded { _ in dragStart = nil }
    }

    /// Clamped so dragging past a minimum doesn't leave a dead zone on the way back.
    private func setFraction(_ value: Double) {
        let range = layout.fractionRange(total: width)
        fraction = min(max(value, range.lowerBound), range.upperBound)
    }
}
