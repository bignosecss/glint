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

    static func run(
        panel: PanelController, model: PanelModel, monitor: SelectionMonitor,
        statusMenu: NSMenu?, backgroundApp: NSRunningApplication?
    ) async -> Int32 {
        startWatchdog(seconds: 150)

        // The status menu must advertise the chords Carbon registers. It is
        // read from the live NSMenu, so a regression to AppKit's default ⌘
        // mask fails here instead of after a user presses ⌘T.
        if let statusMenu {
            let expected: [(String, String, NSEvent.ModifierFlags)] = [
                ("翻译选区", "t", [.control, .option]),
                ("解释选区", "e", [.control, .option]),
                ("朗读选区", "r", [.control, .option]),
                ("设置…", ",", [.command]),
                ("退出 Glint", "q", [.command]),
            ]
            for (title, key, modifiers) in expected {
                let item = statusMenu.items.first { $0.title == title }
                let actual = item?.keyEquivalentModifierMask
                    .intersection(.deviceIndependentFlagsMask) ?? []
                check(
                    "status menu \(title) uses \(key)",
                    item?.keyEquivalent == key && actual == modifiers,
                    "key=\(item?.keyEquivalent ?? "nil") mask=\(actual.rawValue)"
                )
            }
        } else {
            check("status menu is available", false)
        }

        // The panel belongs to the Space it was presented on. Leaving the
        // Space group unspecified at this non-normal level defaults to
        // `.transient`, which floats in every Space.
        let behavior = panel.collectionBehavior
        check("panel is managed in Spaces", behavior.contains(.managed))
        check("panel is not transient", !behavior.contains(.transient))
        check("panel moves to the active Space", behavior.contains(.moveToActiveSpace))
        check("panel does not join every Space", !behavior.contains(.canJoinAllSpaces))
        check("panel is not stationary", !behavior.contains(.stationary))
        check("panel overlays full-screen apps", behavior.contains(.fullScreenAuxiliary))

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

        // 5b. Back returns to the action toolbar with the same selection. The
        // result is dropped, and the panel shrinks back to the chips instead
        // of keeping the result's height.
        if await pressWhenReady("返回操作") != nil {
            await settle(0.5)
            check("back returns to the action toolbar", !model.hasResult, "phase=\(model.phase)")
            check("back clears the result text", model.result.isEmpty, String(model.result.prefix(40)))
            check(
                "back restores the compact height",
                abs(panel.frame.height - toolbarHeight) <= 2,
                "\(Int(panel.frame.height)) vs \(Int(toolbarHeight))"
            )
            let chips = AXDriver.titles()
            check(
                "back shows the action chips",
                chips.contains { $0.contains("翻译") } && chips.contains { $0.contains("修正") },
                chips.joined(separator: " · ")
            )
            // The same selection must still run an action after the trip.
            _ = await pressWhenReady("翻译")
            let reran = await waitUntil(60) {
                if case .done = model.phase { return true }
                if case .failed = model.phase { return true }
                return false
            }
            check("back keeps the selection usable", reran, "phase=\(model.phase)")
        } else {
            check("pressed 返回操作", false, "button not found")
        }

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

            // Listen first, then replace. Speech is driven by the result, so
            // it must work before and after the write-back.
            _ = await pressWhenReady("朗读")
            await settle(0.4)
            check(
                "result speech is acknowledged before replace",
                model.speech.phase != .idle,
                "phase=\(model.speech.phase)"
            )
            await settle(1.6)
            check(
                "result speech starts before replace",
                model.speech.isSpeaking,
                "isSpeaking=\(model.speech.isSpeaking)"
            )
            model.stopSpeaking()
            check(
                "stop before replace returns speech to idle",
                model.speech.phase == .idle,
                "phase=\(model.speech.phase)"
            )

            let frameBeforeReplace = panel.frame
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
            // The panel must stay put and stay open: the user may want to hear
            // the result after writing it back.
            check("replace keeps the panel open", panel.isVisible)
            check(
                "replace does not move or resize the panel",
                abs(panel.frame.minX - frameBeforeReplace.minX) <= 1
                    && abs(panel.frame.minY - frameBeforeReplace.minY) <= 1
                    && abs(panel.frame.width - frameBeforeReplace.width) <= 1
                    && abs(panel.frame.height - frameBeforeReplace.height) <= 1,
                String(
                    format: "before %.0f,%.0f %.0fx%.0f after %.0f,%.0f %.0fx%.0f",
                    frameBeforeReplace.minX, frameBeforeReplace.minY,
                    frameBeforeReplace.width, frameBeforeReplace.height,
                    panel.frame.minX, panel.frame.minY,
                    panel.frame.width, panel.frame.height
                )
            )
            check("replace shows its confirmation", model.didReplace)
            // A second press must not insert the result again. The control is
            // disabled after the first write; success or refusal, the text is
            // the evidence.
            _ = AXDriver.press("替换")
            await settle(0.4)
            check(
                "a second replace does not write again",
                fixture.string == expected,
                fixture.string
            )

            // The AX press above may be refused because the control is
            // disabled; call the model directly so the didReplace guard itself
            // is what refuses the second write.
            let afterSecondPress = fixture.string
            model.replace()
            await settle(0.3)
            check(
                "a direct second replace is refused by the model guard",
                fixture.string == afterSecondPress,
                fixture.string
            )
            check("replace closes the replace gate", !model.canReplace)

            // Replace first, listen after.
            _ = await pressWhenReady("朗读")
            await settle(0.4)
            check(
                "result speech is acknowledged after replace",
                model.speech.phase != .idle,
                "phase=\(model.speech.phase)"
            )
            await settle(1.6)
            check(
                "result speech starts after replace",
                model.speech.isSpeaking,
                "isSpeaking=\(model.speech.isSpeaking)"
            )
            model.stopSpeaking()
            check(
                "stop after replace returns speech to idle",
                model.speech.phase == .idle,
                "phase=\(model.speech.phase)"
            )
            check("panel survives replace and speech", panel.isVisible)

            // A regenerated result is a new payload, so the confirmation must
            // clear and the replace control must come back.
            _ = await pressWhenReady("重新生成")
            await settle(0.2)
            check("regenerating clears the replace confirmation", !model.didReplace)
            _ = await waitUntil(60) {
                if case .done = model.phase { return true }
                if case .failed = model.phase { return true }
                return false
            }
            // Close before the hot-key phase: it proves the hot key reopens a
            // hidden panel, not that an already-visible one stayed visible.
            _ = await pressWhenReady("关闭")
            await settle(0.4)
            check("panel closes after the replace flow", !panel.isVisible)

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
        // Post only once AX already reads the fixture: a mouse-up before focus
        // lands makes the monitor read another app and looks like a broken
        // monitor.
        var mouseOpened = false
        var attempts = 0
        var focusReady = false
        for _ in 0..<5 where !mouseOpened {
            attempts += 1
            // `replace` rewrote this sentence earlier in the run; restore it
            // so the readiness probe below has a known selection to find.
            document.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            fixture.string = "The quick brown fox jumps over the lazy dog."
            fixture.setSelectedRange(NSRange(location: 4, length: 15))
            focusReady = await waitUntil(2) {
                NSApp.isActive && document.isKeyWindow
                    && SelectionReader.read(allowClipboardFallback: false)?
                        .trimmed == "quick brown fox"
            }
            monitor.simulateMouseUp(
                at: NSPoint(x: document.frame.midX, y: document.frame.midY)
            )
            mouseOpened = await waitUntil(3) { panel.isVisible }
        }
        // A global monitor never sees an event delivered to Glint's own
        // window, so the monitor's entry point is called directly with the
        // fixture focused. Five attempts cover AX focus lag; a dead monitor or
        // reader fails all five. `focusReady` distinguishes an environment
        // that never focused the fixture from a broken monitor.
        check(
            "mouse-up on a selection opens the toolbar", mouseOpened,
            "attempts=\(attempts) focusReady=\(focusReady)"
        )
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
        let screenHeight = NSScreen.screens.first?.frame.height ?? 900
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
        // background is the only way to move it. The blank region is the
        // padding around the content; every edge and corner must be a handle,
        // so the property sweeps one press point per region and requires the
        // window to follow that drag exactly.
        //
        // This replaced a single left-edge drag. That one point was enough to
        // catch a `WindowDragGesture` that received the drag in a bare
        // `NSPanel` but never moved the window, yet it left the rest of the
        // blank region unproven. The sweep keeps any future drag mechanism
        // honest on every edge and corner.
        let dragPoints: [(name: String, x: CGFloat, y: CGFloat)] = [
            ("left edge", 0.015, 0.5),
            ("right edge", 0.985, 0.5),
            ("top edge", 0.5, 0.95),
            ("bottom edge", 0.5, 0.05),
            ("top-right corner", 0.985, 0.9),
            ("bottom-left corner", 0.015, 0.1)
        ]
        let dragDeltas: [NSSize] = [
            NSSize(width: -120, height: 70),
            NSSize(width: 90, height: -40),
            NSSize(width: -60, height: -50),
            NSSize(width: 110, height: 30),
            NSSize(width: -80, height: 60),
            NSSize(width: 70, height: -70)
        ]
        // A drag may lose a few points to event coalescing, but it must never
        // add travel: an overshoot means motion was applied twice. Normalise
        // the sign first, because `want` is negative for three of the sweeps.
        func near(_ actual: CGFloat, _ want: CGFloat) -> Bool {
            let sign: CGFloat = want < 0 ? -1 : 1
            let moved = actual * sign
            let want = abs(want)
            return moved - want <= 1 && want - moved <= max(3, want * 0.1)
        }

        // The grab point is an offset, so its tolerance is fixed: a 10% bound
        // on an absolute screen coordinate would hide a lost grab offset.
        func holdsGrab(_ actual: CGPoint, _ start: NSPoint, _ delta: NSSize) -> Bool {
            abs(actual.x - (start.x + delta.width)) <= 4
                && abs(actual.y - (start.y + delta.height)) <= 4
        }

        @MainActor
        func dragTrial(
            _ name: String, by delta: NSSize, start: (NSRect) -> NSPoint?
        ) async {
            model.presentToolbar(for: selection)
            panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480),
                          interactive: false)
            await settle(0.5)
            guard let press = start(panel.frame) else {
                check("blank background drags the panel [\(name)]", false,
                      "press point unavailable")
                return
            }
            let startOrigin = panel.frame.origin
            guard let drag = await dragPanelBackground(panel, from: press, by: delta)
            else {
                check("blank background drags the panel [\(name)]", false,
                      "no HID event source")
                return
            }
            let left = drag.origin.x - drag.end.x
            let up = drag.end.y - drag.origin.y
            let wantLeft = -drag.delta.width
            let wantUp = drag.delta.height
            check(
                "blank background drags the panel [\(name)]",
                near(left, wantLeft) && near(up, wantUp),
                "moved (\(Int(left)),\(Int(up))) of "
                    + "(\(Int(wantLeft)),\(Int(wantUp)))"
            )
            // Distance alone would pass a mechanism that loses the grab
            // offset and snaps the panel's corner under the pointer.
            let expected = NSPoint(
                x: startOrigin.x + delta.width,
                y: startOrigin.y + delta.height
            )
            check(
                "drag ends at the grab point [\(name)]",
                holdsGrab(drag.end, startOrigin, delta),
                String(
                    format: "ended %.0f,%.0f expected %.0f,%.0f",
                    drag.end.x, drag.end.y, expected.x, expected.y
                )
            )
        }

        for (index, point) in dragPoints.enumerated() {
            let delta = dragDeltas[index % dragDeltas.count]
            await dragTrial(point.name, by: delta) { frame in
                NSPoint(
                    x: frame.minX + point.x * frame.width,
                    y: frame.minY + point.y * frame.height
                )
            }
        }

        // The toolbar's flexible spacer is interior blank, not the outer ring;
        // locate it between the frames of its two neighbours.
        await dragTrial("toolbar spacer", by: NSSize(width: 70, height: -60)) { frame in
            guard let rewrite = AXDriver.frame(containing: "修正"),
                  let close = AXDriver.frame(containing: "关闭"),
                  close.minX > rewrite.maxX + 6
            else { return nil }
            return NSPoint(x: (rewrite.maxX + close.minX) / 2, y: frame.midY)
        }

        // 12. The panel is presented while another app is frontmost, so prove
        // the press anchor and the drag on a panel that appeared over that
        // app. The take-up click may then activate Glint; the assertion below
        // is about the presentation, not the later drag. NSApp.deactivate()
        // alone has no effect on an accessory app, so hand activation to the
        // app that launched the test. It has a window on this Space; Finder
        // can live on another one, and activating it then switches Spaces
        // mid-drag.
        let otherApp = backgroundApp.flatMap {
            $0.isTerminated || $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0
        } ?? NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == "com.apple.finder"
        }
        otherApp?.activate(options: [.activateIgnoringOtherApps])
        let wasInactive = await waitUntil(2) { !NSApp.isActive }
        // Activating another app can switch Spaces (macOS "switch to a Space
        // with open windows" preference). A panel presented or clicks posted
        // during the switch animation are dropped, so let the transition end
        // before the drag trial.
        await settle(1.0)
        await dragTrial("app inactive", by: NSSize(width: -90, height: 50)) { frame in
            NSPoint(x: frame.minX + 0.015 * frame.width, y: frame.midY)
        }
        check("the panel was presented while the app was inactive", wasInactive)
        NSApp.activate(ignoringOtherApps: true)
        await settle(0.3)

        check("panel survives the drag", panel.isVisible)

        // 13. The drag layer sits behind the content; a real mouse press, not
        // an AX action, must still reach a button. Clicking ✕ is the cheapest
        // proof that the gesture has not taken the controls' clicks.
        model.presentToolbar(for: selection)
        panel.present(anchorAXRect: nil, fallbackPoint: NSPoint(x: 700, y: 480),
                      interactive: false)
        await settle(0.5)
        if let close = AXDriver.frame(containing: "关闭") {
            var clicked = false
            for _ in 0..<2 where !clicked {
                await clickMouse(at: NSPoint(x: close.midX, y: close.midY))
                clicked = await waitUntil(1.5) { !panel.isVisible }
            }
            check(
                "a real click on 关闭 closes the panel", clicked,
                String(format: "button frame %.0f,%.0f", close.minX, close.minY)
            )
        } else {
            check("a real click on 关闭 closes the panel", false, "no AX frame")
        }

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

    /// CGEvent coordinates are top-left based at the primary display, the same
    /// screen `SelectionReader.cocoaRect` flips for AX frames. `NSScreen.main`
    /// can be a different display on a multi-monitor desk.
    private static func cgPoint(fromCocoa cocoa: NSPoint) -> CGPoint? {
        guard let primary = NSScreen.screens.first else { return nil }
        return CGPoint(x: cocoa.x, y: primary.frame.height - cocoa.y)
    }

    /// Move the pointer without generating a click.
    private static func warpCursor(to cocoa: NSPoint) {
        guard let point = cgPoint(fromCocoa: cocoa) else { return }
        CGWarpMouseCursorPosition(point)
    }

    /// A real left click at a Cocoa point, so the panel's hit-testing is
    /// exercised rather than an AX action.
    private static func clickMouse(at cocoa: NSPoint) async {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let point = cgPoint(fromCocoa: cocoa)
        else { return }
        CGWarpMouseCursorPosition(point)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(
                mouseEventSource: source, mouseType: type,
                mouseCursorPosition: point, mouseButton: .left
            )?.post(tap: .cghidEventTap)
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
    }

    /// Drag the panel from a blank point. The first press makes the
    /// nonactivating panel key; the second crosses the gesture's recognition
    /// threshold and drags. Returns the origin after that first movement (the
    /// take-up), the origin after the last dragged event, and the travel
    /// posted after the take-up. Deltas are Cocoa points (y up); CGEvent y is
    /// top-left based.
    private static func dragPanelBackground(
        _ panel: PanelController, from cocoa: NSPoint, by delta: NSSize
    ) async -> (origin: NSPoint, end: NSPoint, delta: NSSize)? {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let start = cgPoint(fromCocoa: cocoa)
        else { return nil }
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
        // The first click makes a nonactivating panel key, and on an inactive
        // app it may also activate it. A second click posted during that
        // transition can be dropped, leaving no drag at all. Wait for the
        // activation to finish before starting the drag gesture.
        _ = await waitUntil(1.5) { NSApp.isActive }
        try? await Task.sleep(nanoseconds: 200_000_000)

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
        if let lift = cgPoint(fromCocoa: NSPoint(x: inside.midX, y: inside.midY)) {
            CGWarpMouseCursorPosition(lift)
            post(.leftMouseUp, lift)
        }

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

    /// The button's frame in Cocoa screen coordinates, for real mouse clicks
    /// and for finding blank space between two controls.
    static func frame(containing needle: String) -> CGRect? {
        guard let hit = collectButtons().first(where: { $0.label.contains(needle) }),
              let position = axPoint(hit.element, kAXPositionAttribute),
              let viewSize = axSize(hit.element, kAXSizeAttribute)
        else { return nil }
        return SelectionReader.cocoaRect(
            fromAX: CGRect(origin: position, size: viewSize)
        )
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

    private static func axPoint(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let raw = value(element, name), CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    private static func axSize(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let raw = value(element, name), CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(raw as! AXValue, .cgSize, &size) ? size : nil
    }
}
