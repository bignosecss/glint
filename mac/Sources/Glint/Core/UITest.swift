import AppKit
import ApplicationServices

/// Drives the real panel through Accessibility and checks that it stays
/// responsive. This is the machine testing itself: no human clicks, no
/// screenshots to eyeball.
///
///   Glint.app/Contents/MacOS/Glint --uitest
///
/// Exits 0 when every check passes, 1 on a failed check, 2 if the main thread
/// stops responding (the watchdog fires from a background thread).
@MainActor
enum UITest {
    private static var checks: [(name: String, ok: Bool, detail: String)] = []
    private static let heartbeat = Heartbeat()
    private static let selection = TextSelection(
        text: "The quick brown fox jumps over the lazy dog.",
        axRect: nil,
        elementFrame: nil,
        fallbackPoint: nil,
        source: .accessibility
    )

    static func run(panel: PanelController, model: PanelModel) async -> Int32 {
        startWatchdog(seconds: 150)

        model.presentToolbar(for: selection)
        panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480), interactive: false)
        await settle(0.6)
        heartbeat.start()
        check("panel is visible", panel.isVisible)

        // 1. The toolbar the user asked for: 翻译 / 解释 / 朗读 / 修正.
        let toolbar = AXDriver.titles()
        for expected in ["翻译", "解释", "朗读", "修正", "关闭"] {
            check("toolbar exposes \(expected)", toolbar.contains { $0.contains(expected) },
                  toolbar.joined(separator: " · "))
        }

        // 2. Speak the selection (no model involved).
        if let hit = await pressWhenReady("朗读") {
            check("pressed 朗读", true, hit)
            // `speak()` sets `preparing` synchronously, before any await, so
            // the press is acknowledged even while the first audio is still
            // in flight.
            check(
                "press acknowledges before audio",
                model.speech.phase != .idle,
                "phase=\(model.speech.phase)"
            )
            await settle(1.6)
            check("speech started", model.speech.isSpeaking, "isSpeaking=\(model.speech.isSpeaking)")
            check(
                "speaking phase while audio plays",
                model.speech.phase == .speaking,
                "phase=\(model.speech.phase)"
            )
            model.stopSpeaking()
            check(
                "stop returns speech to idle",
                model.speech.phase == .idle,
                "phase=\(model.speech.phase)"
            )
            check("panel survives 朗读", panel.isVisible, "hasResult=\(model.hasResult)")
        } else {
            check("pressed 朗读", false, "button not found")
        }

        // 3. Translate, and watch the panel grow as tokens arrive.
        if !panel.isVisible {
            model.presentToolbar(for: selection)
            panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480),
                          interactive: false)
            await settle(0.4)
        }
        let toolbarHeight = model.contentHeight
        if let hit = await pressWhenReady("翻译") {
            check("pressed 翻译", true, hit)
        } else {
            check("pressed 翻译", false, "button not found")
        }
        let translated = await waitUntil(60) {
            if case .done = model.phase { return true }
            if case .failed = model.phase { return true }
            return false
        }
        let result = model.result
        check("translate finished", translated, "phase=\(model.phase)")
        check("translate produced text", !result.isEmpty, String(result.prefix(60)))
        check("panel grew for the result", model.contentHeight > toolbarHeight + 20,
              "\(Int(toolbarHeight)) → \(Int(model.contentHeight))")
        check("panel stayed on screen", panelIsOnScreen(panel))

        // 4. The result header replaces the chips; 关闭 must still work.
        let header = AXDriver.titles()
        check("result header has copy", header.contains { $0.contains("复制") }, header.joined(separator: " · "))
        if await pressWhenReady("关闭") != nil {
            await settle(0.4)
            check("panel closed", !panel.isVisible)
        } else {
            check("pressed 关闭", false, "button not found")
        }

        // 5. Explain on the same selection. Re-presenting a toolbar after a
        // result must not inherit the result's height.
        model.presentToolbar(for: selection)
        panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480), interactive: false)
        await settle(0.5)
        check(
            "re-presented toolbar is compact",
            abs(panel.frame.height - toolbarHeight) <= 2,
            "\(Int(panel.frame.height)) vs \(Int(toolbarHeight)) (content \(Int(model.contentHeight)))"
        )
        _ = await pressWhenReady("解释")
        let explained = await waitUntil(60) {
            if case .done = model.phase { return true }
            if case .failed = model.phase { return true }
            return false
        }
        check("explain finished", explained, "phase=\(model.phase)")
        check("explain produced text", !model.result.isEmpty, String(model.result.prefix(60)))

        // 6. Hammer the main action: five clicks, fast. A blocking resize or a
        // deadlock would show up as a gap in the heartbeat.
        model.presentToolbar(for: selection)
        panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480), interactive: false)
        await settle(0.5)
        for _ in 0..<5 {
            _ = await pressWhenReady("翻译", attempts: 3)
            await settle(0.12)
        }
        _ = await waitUntil(60) {
            if case .done = model.phase { return true }
            if case .failed = model.phase { return true }
            return false
        }
        // 7. The user's actual path: a live text selection, read through the
        // same AX call the mouse monitor uses, plus the ⌃⌥T hot key.
        let (document, fixture) = makeSelectionWindow()
        await settle(0.3)
        // The window server can deliver focus after the fixture exists, so a
        // single read races it. Re-assert focus and selection, then retry.
        let releasePoint = NSPoint(x: 640, y: 420)
        var selectionRead: TextSelection?
        for _ in 0..<10 {
            document.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            fixture.setSelectedRange(NSRange(location: 4, length: 15))
            await settle(0.1)
            selectionRead = SelectionReader.read(
                allowClipboardFallback: false, at: releasePoint
            )
            if selectionRead?.trimmed == "quick brown fox" { break }
        }
        check(
            "AX reads a live selection",
            selectionRead?.trimmed == "quick brown fox",
            selectionRead?.trimmed ?? "nil"
        )
        check(
            "selection keeps the mouse-up point",
            selectionRead?.fallbackPoint == releasePoint,
            String(describing: selectionRead?.fallbackPoint)
        )
        if let frame = selectionRead?.elementFrame {
            let cocoa = SelectionReader.cocoaRect(fromAX: frame)
            check(
                "AX exposes the focused element's frame",
                cocoa.insetBy(dx: -8, dy: -8).contains(
                    NSPoint(x: document.frame.midX, y: document.frame.midY)
                ),
                String(
                    format: "%.0f,%.0f %.0fx%.0f",
                    cocoa.minX, cocoa.minY, cocoa.width, cocoa.height
                )
            )
        } else {
            check("AX exposes the focused element's frame", false, "nil")
        }
        if let selectionRead {
            model.presentToolbar(for: selectionRead)
            panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480),
                          interactive: false)
            await settle(0.4)
            check("toolbar appears for a selection", panel.isVisible)

            // Translate the live selection, then exercise the two write paths.
            _ = await pressWhenReady("翻译")
            let liveDone = await waitUntil(60) {
                if case .done = model.phase { return true }
                if case .failed = model.phase { return true }
                return false
            }
            check("live selection translated", liveDone, "phase=\(model.phase)")
            let liveResult = model.result

            _ = await pressWhenReady("复制")
            await settle(0.25)
            check(
                "copy puts the result on the pasteboard",
                NSPasteboard.general.string(forType: .string) == liveResult,
                NSPasteboard.general.string(forType: .string) ?? "nil"
            )

            _ = await pressWhenReady("替换")
            await settle(0.6)
            // The selection is "quick brown fox" inside the fixture sentence.
            // Assert the exact post-write sentence so a result that happens to
            // contain the source phrase (the stub echoes it) still proves the
            // write landed in the selection, not appended after it.
            let expected = "The " + liveResult + " jumps over the lazy dog."
            check(
                "replace writes back into the source field",
                fixture.string == expected,
                fixture.string
            )
            check("replace closes the panel", !panel.isVisible)

        }

        // 8. Hot key delivery: post ⌃⌥T like the keyboard would. Re-assert
        // focus first — writing back may have moved it, and the test must not
        // conflate "focus lost" with "hot key broken".
        document.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        fixture.setSelectedRange(NSRange(location: 4, length: 8))
        await settle(0.5)
        let beforeHotKey = SelectionReader.read(allowClipboardFallback: false)
        check(
            "selection readable before hot key",
            beforeHotKey?.trimmed.isEmpty == false,
            beforeHotKey?.trimmed ?? "nil"
        )
        postTranslateHotKey()
        let hotKeyOpened = await waitUntil(6) { panel.isVisible }
        check("⌃⌥T opens the panel", hotKeyOpened)
        _ = await waitUntil(60) {
            if case .done = model.phase { return true }
            if case .failed = model.phase { return true }
            return false
        }
        check("hot key path produced text", !model.result.isEmpty, String(model.result.prefix(40)))
        _ = await pressWhenReady("关闭")
        await settle(0.8)

        // 9. The mouse path. A stray mouse-up is enough: the monitor only needs
        // the event to fire, then it reads the focused element's selection.
        var mouseOpened = false
        var attempts = 0
        for _ in 0..<5 where !mouseOpened {
            attempts += 1
            document.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            fixture.setSelectedRange(NSRange(location: 4, length: 15))
            await settle(0.5)
            postMouseUp(inWindow: document)
            mouseOpened = await waitUntil(3) { panel.isVisible }
        }
        // A synthetic mouse-up is best-effort: the window server may coalesce
        // or drop it. Five attempts keep the check honest without making it
        // flaky — a broken monitor fails all five.
        check("mouse-up on a selection opens the toolbar", mouseOpened, "attempts=\(attempts)")
        if mouseOpened {
            // The panel becomes visible before SwiftUI finishes building its
            // AX tree; wait for the chips instead of reading them once.
            let chipsShown = await waitUntil(3) {
                AXDriver.titles().contains { $0.contains("翻译") }
            }
            check("mouse path shows the action chips", chipsShown)
            _ = await pressWhenReady("关闭")
            await settle(0.3)
        }

        document.orderOut(nil)

        // 10. A point anchor — what a Chromium selection falls back to when
        // the app reports no range bounds — sits on the mouse-up point, not
        // on a pointer that moved while the selection was read. The element
        // frame names the screen the selection lives on.
        _ = await pressWhenReady("关闭")
        await settle(0.3)
        warpCursor(to: NSPoint(x: 300, y: 700))
        let screenHeight = NSScreen.main?.frame.height ?? 900
        let elementAXRect = CGRect(
            x: document.frame.minX,
            y: screenHeight - document.frame.maxY,
            width: document.frame.width,
            height: document.frame.height
        )
        model.presentToolbar(for: selection)
        panel.present(
            anchorAXRect: nil,
            fallbackPoint: releasePoint,
            elementAXRect: elementAXRect,
            interactive: false
        )
        await settle(0.4)
        let anchored = panel.frame
        check(
            "point anchor follows the mouse-up point",
            abs(anchored.midX - releasePoint.x) <= 2
                && abs(anchored.maxY - (releasePoint.y - 12)) <= 2,
            String(
                format: "frame %.0fx%.0f at %.0f,%.0f, release %.0f,%.0f, cursor %.0f,%.0f",
                anchored.width, anchored.height, anchored.minX, anchored.minY,
                releasePoint.x, releasePoint.y,
                NSEvent.mouseLocation.x, NSEvent.mouseLocation.y
            )
        )
        _ = await pressWhenReady("关闭")
        await settle(0.3)

        // 11. A borderless panel has no title bar, so dragging its blank
        // background is the only way to move it. The drag loop takes a moment
        // to start following the cursor, so measure the travel that landed
        // rather than the exact distance posted.
        model.presentToolbar(for: selection)
        panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480),
                      interactive: false)
        await settle(0.5)
        if let drag = await dragPanelBackground(
            panel, by: NSSize(width: -120, height: 70)
        ) {
            let left = drag.origin.x - drag.end.x
            let up = drag.end.y - drag.origin.y
            let wantLeft = -drag.delta.width
            let wantUp = drag.delta.height
            check(
                "blank background drags the panel",
                left >= wantLeft * 0.6 && left <= wantLeft + 4
                    && up >= wantUp * 0.6 && up <= wantUp + 4,
                "moved (\(Int(left)),\(Int(up))) of "
                    + "(\(Int(wantLeft)),\(Int(wantUp)))"
            )
        } else {
            check("blank background drags the panel", false, "no HID event source")
        }
        check("panel survives the drag", panel.isVisible)

        heartbeat.stop()
        check("no main-thread stall over 350 ms", heartbeat.maxGap < 0.35,
              String(format: "max gap %.0f ms", heartbeat.maxGap * 1000))

        _ = AXDriver.press("关闭")
        await settle(0.3)

        let failures = checks.filter { !$0.ok }
        for check in checks {
            print("\(check.ok ? "ok  " : "FAIL")  \(check.name)\(check.detail.isEmpty ? "" : "  [\(check.detail)]")")
        }
        writeReport(passed: failures.isEmpty)
        print(failures.isEmpty ? "UITEST PASSED" : "UITEST FAILED (\(failures.count))")
        return failures.isEmpty ? 0 : 1
    }

    // MARK: - Helpers

    /// SwiftUI rebuilds its AX tree around state changes; a single lookup can
    /// land in that window. Retry briefly instead of failing the whole phase.
    private static func pressWhenReady(_ name: String, attempts: Int = 12) async -> String? {
        for _ in 0..<attempts {
            if let hit = AXDriver.press(name) { return hit }
            await settle(0.15)
        }
        return nil
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        checks.append((name, ok, detail))
        if !ok { Log.error("uitest failed: \(name) \(detail)") }
    }

    private static func settle(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func waitUntil(
        _ seconds: Double,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    /// A window with a real text selection, so AX has something to read that
    /// is not the panel itself.
    private static func makeSelectionWindow() -> (NSWindow, NSTextView) {
        let window = NSWindow(
            contentRect: NSRect(x: 260, y: 260, width: 420, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "Glint selection fixture"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 120))
        let textView = NSTextView(frame: scroll.bounds)
        textView.string = "The quick brown fox jumps over the lazy dog."
        textView.isEditable = true
        scroll.documentView = textView
        window.contentView = scroll
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        textView.setSelectedRange(NSRange(location: 4, length: 15))
        return (window, textView)
    }

    /// Move the pointer without generating a click. CGEvent coordinates are
    /// top-left based; NSScreen is bottom-left.
    private static func warpCursor(to cocoa: NSPoint) {
        guard let screen = NSScreen.main else { return }
        CGWarpMouseCursorPosition(CGPoint(x: cocoa.x, y: screen.frame.height - cocoa.y))
    }

    /// Post a single mouse-up over the fixture window. CGEvent coordinates are
    /// top-left based; NSScreen is bottom-left.
    private static func postMouseUp(inWindow window: NSWindow) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let screen = NSScreen.main
        else { return }
        let cocoa = NSPoint(x: window.frame.midX, y: window.frame.midY)
        let global = CGPoint(x: cocoa.x, y: screen.frame.height - cocoa.y)
        // A synthetic click only reaches the window under the cursor; move it
        // first so the window server routes the event to our fixture.
        CGWarpMouseCursorPosition(global)
        CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: global,
            mouseButton: .left
        )?.post(tap: .cghidEventTap)
    }

    /// Drag the panel by a blank point near its left edge. The first press
    /// makes the nonactivating panel key; the second starts the drag, and its
    /// first movement only takes up the window-drag threshold. Returns the
    /// origin once the drag is live, the origin after the last dragged event,
    /// and the travel posted after the threshold. Deltas are Cocoa points
    /// (y up); CGEvent y is top-left based.
    private static func dragPanelBackground(
        _ panel: PanelController, by delta: NSSize
    ) async -> (origin: NSPoint, end: NSPoint, delta: NSSize)? {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let screen = NSScreen.main
        else { return nil }
        let cocoa = NSPoint(x: panel.frame.minX + 6, y: panel.frame.midY)
        let start = CGPoint(x: cocoa.x, y: screen.frame.height - cocoa.y)
        let takeUp = NSSize(width: 0, height: -10)
        let threshold = CGPoint(
            x: start.x + takeUp.width, y: start.y - takeUp.height
        )
        let end = CGPoint(x: start.x + delta.width, y: start.y - delta.height)

        func post(_ type: CGEventType, _ point: CGPoint) {
            CGEvent(
                mouseEventSource: source, mouseType: type,
                mouseCursorPosition: point, mouseButton: .left
            )?.post(tap: .cghidEventTap)
        }

        CGWarpMouseCursorPosition(start)
        post(.leftMouseDown, start)
        post(.leftMouseUp, start)
        try? await Task.sleep(nanoseconds: 100_000_000)

        CGWarpMouseCursorPosition(start)
        post(.leftMouseDown, start)
        try? await Task.sleep(nanoseconds: 60_000_000)
        CGWarpMouseCursorPosition(threshold)
        post(.leftMouseDragged, threshold)
        try? await Task.sleep(nanoseconds: 150_000_000)
        let origin = panel.frame.origin

        let steps = 12
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(
                x: threshold.x + (end.x - threshold.x) * t,
                y: threshold.y + (end.y - threshold.y) * t
            )
            // The drag loop follows the pointer, not the event's position
            // field, so the cursor has to move like a hand would move it.
            CGWarpMouseCursorPosition(point)
            post(.leftMouseDragged, point)
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        let dragged = panel.frame.origin
        // Lift inside the panel: a stray mouse-up elsewhere is a selection
        // click, which would re-present the panel before the check reads it.
        let inside = panel.frame
        let lift = CGPoint(x: inside.midX, y: screen.frame.height - inside.midY)
        CGWarpMouseCursorPosition(lift)
        post(.leftMouseUp, lift)

        return (
            origin,
            dragged,
            NSSize(
                width: delta.width - takeUp.width,
                height: delta.height - takeUp.height
            )
        )
    }

    /// Virtual key 17 is T. Posting through the HID tap exercises the same
    /// Carbon hot key path as a physical key press.
    private static func postTranslateHotKey() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let down = CGEvent(keyboardEventSource: source, virtualKey: 17, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 17, keyDown: false)
        down?.flags = [.maskControl, .maskAlternate]
        up?.flags = [.maskControl, .maskAlternate]
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private static func panelIsOnScreen(_ panel: PanelController) -> Bool {
        guard let screen = NSScreen.main else { return false }
        return screen.visibleFrame.insetBy(dx: -1, dy: -1).contains(panel.frame)
    }

    private static func writeReport(passed: Bool) {
        let payload: [String: Any] = [
            "passed": passed,
            "maxGapMs": Int(heartbeat.maxGap * 1000),
            "checks": checks.map { ["name": $0.name, "ok": $0.ok, "detail": $0.detail] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/glint-uitest.json"))
        }
    }

    /// Fires from a background thread, so a frozen main thread cannot hide.
    private static func startWatchdog(seconds: Double) {
        Task.detached {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !FileManager.default.fileExists(atPath: "/tmp/glint-uitest.json") else { return }
            let payload: [String: Any] = [
                "passed": false,
                "error": "main thread stalled for \(Int(seconds))s",
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/glint-uitest-timeout.json"))
            }
            exit(2)
        }
    }
}

@MainActor
final class Heartbeat {
    private var timer: Timer?
    private var last = Date()
    private(set) var maxGap: TimeInterval = 0

    func start() {
        last = Date()
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Date()
            self.maxGap = max(self.maxGap, now.timeIntervalSince(self.last))
            self.last = now
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// AX calls on the app's own process execute the accessibility handler inline
/// on the calling thread. SwiftUI asserts that thread is the main actor, so
/// these *must* run on the main thread — doing them off-main crashes inside
/// `MainActor.assumeIsolated`.
@MainActor
enum AXDriver {
    static func titles() -> [String] {
        collectButtons().map(\.label)
    }

    @discardableResult
    static func press(_ needle: String) -> String? {
        guard let hit = collectButtons().first(where: { $0.label.contains(needle) }) else {
            return nil
        }
        let status = AXUIElementPerformAction(hit.element, kAXPressAction as CFString)
        return status == .success ? hit.label : nil
    }

    private struct Found {
        let element: AXUIElement
        let label: String
    }

    private static func collectButtons() -> [Found] {
        let app = AXUIElementCreateApplication(getpid())
        var out: [Found] = []
        walk(app, depth: 0, into: &out)
        return out
    }

    private static func walk(_ element: AXUIElement, depth: Int, into out: inout [Found]) {
        guard depth < 14 else { return }
        if attribute(element, kAXRoleAttribute) == "AXButton" {
            let parts = [
                attribute(element, kAXTitleAttribute),
                attribute(element, kAXDescriptionAttribute),
                attribute(element, kAXHelpAttribute),
            ].compactMap { $0 }.filter { !$0.isEmpty }
            if !parts.isEmpty {
                out.append(Found(element: element, label: parts.joined(separator: " · ")))
            }
        }
        if let children = value(element, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children { walk(child, depth: depth + 1, into: &out) }
        }
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success
        else { return nil }
        return raw
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> String? {
        value(element, name) as? String
    }
}
