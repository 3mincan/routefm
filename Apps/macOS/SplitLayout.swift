import SwiftUI

/// Lays out `leading`, `handle`, `trailing` side by side at full height, giving `leading`
/// `fraction` of the width (minus the handle) while respecting both minimum widths.
/// With a single subview it simply fills the bounds.
struct SplitLayout: Layout {
    var fraction: Double
    var handleWidth: CGFloat
    var minLeading: CGFloat
    var minTrailing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else {
            for subview in subviews {
                subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
            }
            return
        }
        let leading = leadingWidth(total: bounds.width)
        let trailing = max(bounds.width - leading - handleWidth, 0)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: leading, height: bounds.height))
        subviews[1].place(
            at: CGPoint(x: bounds.minX + leading, y: bounds.minY),
            proposal: ProposedViewSize(width: handleWidth, height: bounds.height)
        )
        subviews[2].place(
            at: CGPoint(x: bounds.minX + leading + handleWidth, y: bounds.minY),
            proposal: ProposedViewSize(width: trailing, height: bounds.height)
        )
    }

    func leadingWidth(total: CGFloat) -> CGFloat {
        let range = fractionRange(total: total)
        return max(total - handleWidth, 0) * min(max(fraction, range.lowerBound), range.upperBound)
    }

    /// The fractions that keep both sides at or above their minimum widths.
    func fractionRange(total: CGFloat) -> ClosedRange<Double> {
        let available = max(total - handleWidth, 1)
        let lower = min(minLeading / available, 0.5)
        let upper = max(1 - minTrailing / available, 0.5)
        return lower ... upper
    }
}
