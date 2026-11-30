import AppKit

/// Watches for "the user just finished dragging a selection" and hands the
/// result over. Debounced, because mouse-up fires before some apps finish
/// publishing the new selection range.
@MainActor
final class SelectionMonitor {
    private var monitor: Any?
    private var pending: DispatchWorkItem?

    /// Return true to skip a click (for example, a click inside our own panel).
    var shouldIgnore: ((CGPoint) -> Bool)?
    var onSelection: ((TextSelection) -> Void)?
    var allowClipboardFallback: () -> Bool = { false }

    func start() {
        stop()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor in self?.scheduleRead(at: point) }
        }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func scheduleRead(at point: CGPoint) {
        guard shouldIgnore?(point) != true else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let selection = SelectionReader.read(
                allowClipboardFallback: self.allowClipboardFallback()
            ), selection.isUseful
            else { return }
            self.onSelection?(selection)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
}
