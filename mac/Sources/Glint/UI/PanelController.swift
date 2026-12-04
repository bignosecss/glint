import AppKit
import SwiftUI

final class GlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the floating panel: glass backdrop, content hosting, geometry and
/// dismissal. Nothing in here knows how a translation is produced.
@MainActor
final class PanelController {
    private let panel: GlassPanel
    private let container = NSView()
    private let vibrancy = NSVisualEffectView()
    private let glass: NSGlassEffectView
    private let hosting: NSHostingView<PanelView>
    private let model: PanelModel
    private let settings: AppSettings

    private var escapeMonitor: Any?
    private var outsideClickMonitor: Any?
    private var pressMonitor: Any?
    private var releaseMonitor: Any?
    private var globalReleaseMonitor: Any?
    private var drag = PanelDragSession()

    private static let cornerRadius: CGFloat = 18

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    var collectionBehavior: NSWindow.CollectionBehavior { panel.collectionBehavior }

    init(model: PanelModel, settings: AppSettings) {
        self.model = model
        self.settings = settings

        hosting = NSHostingView(rootView: PanelView(model: model, settings: settings))
        hosting.sizingOptions = [.preferredContentSize]
        hosting.translatesAutoresizingMaskIntoConstraints = true

        glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = Self.cornerRadius
        glass.wantsLayer = true
        glass.layer?.cornerRadius = Self.cornerRadius
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]
        if #available(macOS 27.0, *) {
            glass.effectIsInteractive = true
        }

        // A vibrancy layer underneath guarantees a legible frosted panel even
        // where the glass effect is subtle (light backdrops, inactive windows).
        vibrancy.material = .popover
        vibrancy.blendingMode = .behindWindow
        vibrancy.state = .active
        vibrancy.wantsLayer = true
        vibrancy.layer?.cornerRadius = Self.cornerRadius
        vibrancy.layer?.masksToBounds = true
        vibrancy.autoresizingMask = [.width, .height]

        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.addSubview(vibrancy)
        container.addSubview(glass)
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        panel = GlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: settings.panelWidth, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        // No `.transient`: that behaviour floats in every Space and hides in
        // Mission Control. `.managed` is explicit because the panel level is
        // not normal — AppKit's level-derived default there is `.transient`.
        // `.moveToActiveSpace`, not `.canJoinAllSpaces`: joining every Space
        // left the panel on the desktop it was opened on (at the same screen
        // coordinates) and over Mission Control. Each present() now follows
        // the Space the user is looking at. `.fullScreenAuxiliary` keeps the
        // panel visible over a full-screen app.
        panel.collectionBehavior = [
            .managed, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle
        ]
        panel.animationBehavior = .utilityWindow
        panel.contentView = container
        panel.alphaValue = 0

        model.requestResize = { [weak self] in self?.resize() }
        model.requestDismiss = { [weak self] in self?.dismiss() }
        model.dragWindow = { [weak self] in self?.dragFrame() }
        model.endWindowDrag = { [weak self] in self?.drag.end() }
        installDragMonitors()
    }

    // MARK: - Presentation

    func present(
        anchorAXRect: CGRect?,
        fallbackPoint: CGPoint? = nil,
        elementAXRect: CGRect? = nil,
        interactive: Bool = true
    ) {
        let anchor: CGRect
        var preferredScreen: NSScreen?
        if let rect = anchorAXRect {
            anchor = SelectionReader.cocoaRect(fromAX: rect)
        } else {
            // A release point captured at mouse-up wins over the live pointer,
            // which may have drifted during the AX retry window.
            let point = PanelGeometry.fallbackPoint(
                releasePoint: fallbackPoint, livePointer: NSEvent.mouseLocation
            )
            anchor = CGRect(x: point.x, y: point.y, width: 0, height: 0)
            // Chromium reports the selected text but a zero-size rect for it,
            // so the pointer is the only position available. The element's
            // frame still says which screen the selection lives on; without
            // that, a pointer that drifted after the mouse-up — or a hot key
            // pressed from another display — opens the panel on the wrong one.
            if let elementAXRect {
                preferredScreen = screen(
                    containing: SelectionReader.cocoaRect(fromAX: elementAXRect)
                )
            }
        }

        // A hosting view only has a fitting size once it is in a window that
        // has laid out, so show first, measure, then place.
        panel.alphaValue = 0
        drag.end()
        // `.moveToActiveSpace` acts on the order-front transition. Ordering a
        // still-visible panel front is a no-op, so without this an already
        // shown panel stays on the Space it was last presented on while the
        // user is looking at another one.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        panel.layoutIfNeeded()
        sizeToFit()
        position(anchor: anchor, on: preferredScreen)
        if interactive { installDismissMonitors() }

        // Set alpha directly. An `animator()` fade depends on the app being
        // active, and this panel exists precisely while another app is
        // frontmost, so the animation may never commit — leaving an
        // invisible window that still reports alpha == 1.
        panel.alphaValue = 1
    }

    private func position(anchor: CGRect, on preferredScreen: NSScreen?) {
        var frame = panel.frame
        let screen = preferredScreen
            ?? NSScreen.screens.first { $0.frame.intersects(anchor) }
            ?? NSScreen.main
        let visible = (screen?.visibleFrame ?? .zero).insetBy(dx: 8, dy: 8)
        frame.origin = PanelGeometry.origin(anchor: anchor, size: frame.size, visible: visible)
        panel.setFrame(frame, display: true)
    }

    func dismiss() {
        removeDismissMonitors()
        drag.end()
        model.reset()
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        panel.alphaValue = 0
    }

    func contains(_ point: CGPoint) -> Bool {
        panel.isVisible && panel.frame.contains(point)
    }

    private func screen(containing rect: CGRect) -> NSScreen? {
        NSScreen.screens.first { $0.frame.intersects(rect) } ?? NSScreen.main
    }

    // MARK: - Geometry

    /// Streaming calls this every ~80 ms. Anything that blocks the main
    /// thread here shows up as a stutter while tokens arrive, so resizing is
    /// always immediate — no `animate:` window animation.
    private func resize() {
        guard panel.isVisible else { return }
        sizeToFit()
    }

    /// Capture the press and release in AppKit, not in the SwiftUI gesture:
    /// a gesture can be cancelled without `onEnded`, and the next press must
    /// start from a fresh origin instead of a stale one. The controller lives
    /// for the app's lifetime, so the monitors are installed once.
    private func installDragMonitors() {
        pressMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) {
            [weak self] event in
            guard let self, event.window === self.panel else { return event }
            self.drag.begin(
                windowOrigin: self.panel.frame.origin,
                pointer: NSEvent.mouseLocation
            )
            return event
        }
        // Ending is deliberately broad and idempotent: a release anywhere
        // must clear the anchor, so `end()` runs for every in-app mouse-up
        // and for mouse-ups another app receives (a drag can end outside the
        // panel). A stale anchor cannot move anything; the next press
        // replaces it regardless.
        releaseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) {
            [weak self] event in
            self?.drag.end()
            return event
        }
        globalReleaseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseUp]
        ) { [weak self] _ in
            Task { @MainActor in self?.drag.end() }
        }
    }

    /// Follow the pointer while the user drags the blank background. The
    /// pointer's screen position is the reference, not the gesture's
    /// translation: the gesture lives in the window's coordinate space, so it
    /// under-reports once the window starts moving with it.
    private func dragFrame() {
        guard let origin = drag.windowOrigin(pointerNow: NSEvent.mouseLocation)
        else { return }
        panel.setFrameOrigin(origin)
    }

    /// Grow/shrink around the bottom edge, so the panel rises away from the
    /// selection instead of covering it.
    private func sizeToFit() {
        panel.contentView?.layoutSubtreeIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let width = max(settings.panelWidth, 220)
        var height = model.contentHeight
        if height < 2 {
            height = hosting.fittingSize.height
        }
        guard height > 1 else { return }
        let target = NSSize(width: ceil(width), height: ceil(height))

        var frame = panel.frame
        frame.size = target

        // During a drag the pointer owns the origin. Clamping here would fight
        // the next drag frame, and a streaming resize arrives every ~80 ms.
        if !drag.isActive, let screen = NSScreen.screens.first(where: {
            $0.frame.intersects(frame)
        }) ?? NSScreen.main {
            let visible = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
            frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
        }

        panel.setFrame(frame, display: true)

        let bounds = NSRect(origin: .zero, size: frame.size)
        container.frame = bounds
        vibrancy.frame = bounds
        glass.frame = bounds
        hosting.frame = bounds
    }

    // MARK: - Dismissal

    private func installDismissMonitors() {
        removeDismissMonitors()

        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) {
            [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in self?.dismiss() }
        }

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) {
            [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self, self.panel.isVisible, !self.panel.frame.contains(point) else {
                    return
                }
                self.dismiss()
            }
        }
    }

    private func removeDismissMonitors() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }
}
