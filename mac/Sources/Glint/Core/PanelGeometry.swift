import CoreGraphics

/// Pure panel placement rules. Kept out of the window controller so the
/// placement invariants can be exercised without a window server.
enum PanelGeometry {
    static let rectGap: CGFloat = 10
    static let pointGap: CGFloat = 12

    /// Where the panel's origin goes. A zero-height anchor is a point (a
    /// Chromium selection with no range bounds); a rect anchor sits below the
    /// selected line unless that would overflow, then above it.
    static func origin(anchor: CGRect, size: CGSize, visible: CGRect) -> CGPoint {
        var x = anchor.midX - size.width / 2
        var y: CGFloat
        if anchor.height > 0 {
            y = anchor.maxY + rectGap
            if y + size.height > visible.maxY {
                y = anchor.minY - size.height - rectGap
            }
        } else {
            y = anchor.minY - size.height - pointGap
        }
        x = min(max(x, visible.minX), visible.maxX - size.width)
        y = min(max(y, visible.minY), visible.maxY - size.height)
        return CGPoint(x: x, y: y)
    }

    /// The point a selection is anchored at when Accessibility reports no
    /// range bounds. The release point captured at mouse-up wins over the
    /// live pointer, which may have drifted during the AX retry window.
    static func fallbackPoint(
        axRect: CGRect?, releasePoint: CGPoint?, livePointer: CGPoint
    ) -> CGPoint? {
        guard axRect == nil else { return nil }
        return releasePoint ?? livePointer
    }
}
