import AppKit

/// Watches for "the user just finished dragging a selection" and hands the
/// result over. Debounced, because mouse-up fires before some apps finish
/// publishing the new selection range.
@MainActor
final class SelectionMonitor {
    private var monitor: Any?
    private var pending: DispatchWorkItem?
    private var generation = 0

    /// Return true to skip a click (for example, a click inside our own panel).
    var shouldIgnore: ((CGPoint) -> Bool)?
    var onSelection: ((TextSelection) -> Void)?
    var allowClipboardFallback: () -> Bool = { false }

    func start() {
        stop()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            // Capture the release point now, not when the panel presents.
            // Apps that expose no selection rect are anchored here, and the
            // read below may take a few hundred milliseconds — long enough for
            // a hand to carry the pointer to another display.
            let point = NSEvent.mouseLocation
            Task { @MainActor in self?.scheduleRead(at: point) }
        }
    }

    func stop() {
        generation += 1
        pending?.cancel()
        pending = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func scheduleRead(at point: CGPoint) {
        guard shouldIgnore?(point) != true else {
            Log.debug("mouse-up ignored inside the panel")
            return
        }
        pending?.cancel()
        generation += 1
        attemptRead(
            at: point,
            generation: self.generation,
            remaining: 6,
            delay: 0.12
        )
    }

    /// A Chromium/Electron app needs a moment after the first AX query before
    /// its web-content tree (and the new selection) is visible. Retry briefly
    /// instead of giving up after the initial debounce. Retries stop as soon as
    /// a new click arrives or a selection is found, so this cannot fire twice.
    private func attemptRead(
        at point: CGPoint,
        generation expected: Int,
        remaining: Int,
        delay: TimeInterval
    ) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, expected == self.generation else { return }
            if let selection = SelectionReader.read(
                allowClipboardFallback: self.allowClipboardFallback(),
                at: point
            ), selection.isUseful {
                Log.debug(
                    "mouse-up selection \(selection.source.rawValue) \(selection.trimmed.count) chars"
                )
                self.onSelection?(selection)
                return
            }
            guard remaining > 0 else {
                Log.debug("mouse-up produced no usable selection")
                return
            }
            self.attemptRead(
                at: point,
                generation: expected,
                remaining: remaining - 1,
                delay: 0.07
            )
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
