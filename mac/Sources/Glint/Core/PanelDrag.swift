import CoreGraphics

/// One background drag, from press to release. Kept pure so the capture, the
/// pointer→window seam and the reset can be tested without a window server.
struct PanelDragSession: Equatable {
    private(set) var windowOrigin: CGPoint?
    private(set) var pointerStart: CGPoint?

    var isActive: Bool { windowOrigin != nil }

    /// Start at the press. Every press replaces whatever a missed release left
    /// behind, so a stale start can never teleport the panel on the next drag.
    mutating func begin(windowOrigin: CGPoint, pointer: CGPoint) {
        self.windowOrigin = windowOrigin
        pointerStart = pointer
    }

    mutating func end() {
        windowOrigin = nil
        pointerStart = nil
    }

    /// Where the window goes for a pointer now at `point`, or nil when no drag
    /// is active. Both points are global Cocoa coordinates (y up); only their
    /// difference is used, so this holds across displays.
    func windowOrigin(pointerNow point: CGPoint) -> CGPoint? {
        guard let windowOrigin, let pointerStart else { return nil }
        return CGPoint(
            x: windowOrigin.x + (point.x - pointerStart.x),
            y: windowOrigin.y + (point.y - pointerStart.y)
        )
    }
}
