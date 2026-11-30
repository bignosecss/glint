import AppKit
import ApplicationServices

/// `--selfcheck` runs the exact selection path against a text view this app
/// owns, then reports every link in the chain. It answers "is Accessibility
/// actually working for *this* build" without needing a second app.
@MainActor
enum SelfCheck {
    private static var window: NSWindow?
    private static var textView: NSTextView?

    static func run(hotKeys: HotKeyCenter, report: @escaping (String) -> Void) {
        var lines: [String] = []
        lines.append("bundle=\(Bundle.main.bundlePath)")
        lines.append("pid=\(getpid()) axTrusted=\(AXIsProcessTrusted())")
        lines.append("monitorsCanFire=\(CGPreflightListenEventAccess())")

        let window = NSWindow(
            contentRect: NSRect(x: 240, y: 240, width: 480, height: 160),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "Glint self-check"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 160))
        let textView = NSTextView(frame: scroll.bounds)
        textView.string = "The quick brown fox jumps over the lazy dog."
        textView.isEditable = true
        textView.isSelectable = true
        scroll.documentView = textView
        window.contentView = scroll
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        textView.setSelectedRange(NSRange(location: 4, length: 15))

        Self.window = window
        Self.textView = textView

        // Let AppKit finish publishing the selection to the AX layer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let focused = Self.describeFocusedElement()
            lines.append(contentsOf: focused)

            let selection = SelectionReader.read(allowClipboardFallback: false)
            if let selection {
                lines.append("read=ok source=\(selection.source.rawValue) chars=\(selection.trimmed.count)")
                lines.append("text=\"\(selection.trimmed)\"")
                lines.append("axRect=\(String(describing: selection.axRect))")
            } else {
                lines.append("read=nil  ← the panel will never appear")
            }

            lines.append("hotkeysRegistered=\(hotKeys.registeredCount) failed=\(hotKeys.failed.sorted())")
            let body = lines.joined(separator: "\n") + "\n"
            try? body.write(toFile: "/tmp/glint-selfcheck.log", atomically: true, encoding: .utf8)
            report(body)
            window.orderOut(nil)
            NSApp.terminate(nil)
        }
    }

    private static func describeFocusedElement() -> [String] {
        let system = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &value
        )
        guard status == .success, let value else {
            return ["focusedElement=nil status=\(status.rawValue)"]
        }
        let element = value as! AXUIElement

        func attribute(_ name: String) -> String {
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success
            else { return "nil" }
            return (raw as? String) ?? "\(String(describing: raw))"
        }

        var rangeValue: CFTypeRef?
        let rangeStatus = AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeValue
        )
        return [
            "focusedRole=\(attribute(kAXRoleAttribute))",
            "focusedSubrole=\(attribute(kAXSubroleAttribute))",
            "focusedApp=\(attribute(kAXTitleAttribute))",
            "selectedTextLen=\((attribute(kAXSelectedTextAttribute)).count)",
            "selectedRangeStatus=\(rangeStatus.rawValue)",
        ]
    }
}
