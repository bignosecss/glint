import CoreGraphics

/// The panel's current content height and the compact toolbar's own height.
/// Re-presenting must start from the toolbar, not the previous result's
/// height: a zero would make the controller fall back to a stale
/// `NSHostingView` fitting size and the toolbar would inherit the result.
struct PanelHeightState: Equatable {
    private(set) var contentHeight: CGFloat = 0
    private(set) var compactHeight: CGFloat = 0

    /// Both entry points start from the toolbar: `present` for a new
    /// selection, `reset` after a dismissal. The names keep the callers'
    /// intent visible; the assignment is deliberately the same.
    mutating func present() {
        contentHeight = compactHeight
    }

    mutating func reset() {
        contentHeight = compactHeight
    }

    /// Returns true when the window should resize.
    @discardableResult
    mutating func measure(_ height: CGFloat, hasResult: Bool) -> Bool {
        guard height > 1 else { return false }
        if !hasResult { compactHeight = height }
        guard abs(height - contentHeight) > 0.5 else { return false }
        contentHeight = height
        return true
    }
}
