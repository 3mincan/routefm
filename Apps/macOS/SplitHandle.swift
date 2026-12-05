import SwiftUI

/// The draggable divider between two split sides: a wide hit area with a visible grip.
struct SplitHandle: View {
    let isDragging: Bool
    @State private var isHovering = false

    var body: some View {
        let isActive = isDragging || isHovering
        ZStack {
            Rectangle()
                .fill(isActive ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.separator.opacity(0.5)))
            Capsule()
                .fill(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 3, height: 32)
        }
        .contentShape(.rect)
        .pointerStyle(.columnResize)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isActive)
    }
}
