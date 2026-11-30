import AppKit
import ApplicationServices

struct TextSelection: Sendable {
    enum Source: String, Sendable {
        case accessibility
        case clipboard
    }

    let text: String
    /// AX coordinates: origin top-left of the primary display.
    let axRect: CGRect?
    let source: Source

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isUseful: Bool { trimmed.count >= 2 }
}

/// Reads and writes the user's selection through the Accessibility API.
///
/// This is the same mechanism every selection-toolbar app uses; there is no
/// private API involved. Two safety rules are non-negotiable here:
///   1. never read from an `AXSecureTextField`,
///   2. never leave the user's pasteboard holding someone else's text.
@MainActor
enum SelectionReader {
    // MARK: - Permission

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    // MARK: - Read

    static func read(allowClipboardFallback: Bool) -> TextSelection? {
        switch readFromAccessibility() {
        case .selection(let selection): return selection
        case .secureField: return nil
        case .none: break
        }

        guard isTrusted else { return nil }

        // Chromium and Electron keep their web-content AX tree dormant until an
        // assistive client touches the application element. Without this nudge
        // the system-wide focused element is `kAXErrorNoValue`, so selecting
        // text in T3 Code, Chrome or any Electron app would never show a panel
        // until some other tool happened to wake accessibility up.
        activateFocusedApplication()
        switch readFromAccessibility() {
        case .selection(let selection): return selection
        case .secureField: return nil
        case .none: break
        }

        guard allowClipboardFallback, isTrusted else { return nil }
        guard let text = copySelection(), !text.isEmpty else { return nil }
        return TextSelection(text: text, axRect: nil, source: .clipboard)
    }

    private enum AXRead {
        case selection(TextSelection)
        case secureField
        case none
    }

    private static func readFromAccessibility() -> AXRead {
        guard let element = focusedElement() else { return .none }
        // A secure field is refused before any read, including the clipboard
        // fallback: never let a password reach the panel or the pasteboard.
        guard !isSecure(element) else { return .secureField }
        guard let text = stringAttribute(element, kAXSelectedTextAttribute), !text.isEmpty
        else { return .none }
        return .selection(
            TextSelection(text: text, axRect: selectionRect(element), source: .accessibility)
        )
    }

    /// Ask the frontmost application for its role. That single AX call is what
    /// makes Chromium/Electron build their web-content accessibility tree; the
    /// monitor's next attempt then reads the selection normally.
    private static func activateFocusedApplication() {
        let system = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            system, kAXFocusedApplicationAttribute as CFString, &value
        ) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            let app = value as! AXUIElement
            _ = stringAttribute(app, kAXRoleAttribute)
            return
        }
        guard let frontmost = NSWorkspace.shared.frontmostApplication else { return }
        let app = AXUIElementCreateApplication(frontmost.processIdentifier)
        _ = stringAttribute(app, kAXRoleAttribute)
    }

    static func write(_ text: String) -> Bool {
        if let element = focusedElement(), !isSecure(element) {
            let status = AXUIElementSetAttributeValue(
                element,
                kAXSelectedTextAttribute as CFString,
                text as CFTypeRef
            )
            if status == .success { return true }
        }

        let saved = Clipboard.snapshot()
        Clipboard.write(text)
        Clipboard.sendCommandV()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Clipboard.restore(saved)
        }
        return true
    }

    // MARK: - Coordinates

    /// AX reports a flipped coordinate space anchored at the primary display.
    static func cocoaRect(fromAX rect: CGRect) -> CGRect {
        guard let primary = NSScreen.screens.first else { return rect }
        return CGRect(
            x: rect.origin.x,
            y: primary.frame.height - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    // MARK: - AX plumbing

    private static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &value
        )
        guard status == .success, let value else { return nil }
        return (value as! AXUIElement)
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return value as? String
    }

    private static func isSecure(_ element: AXUIElement) -> Bool {
        let role = stringAttribute(element, kAXRoleAttribute)
        let subrole = stringAttribute(element, kAXSubroleAttribute)
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" { return true }
        if role == "AXTextField", subrole == "AXSecureTextField" { return true }
        return false
    }

    private static func selectionRect(_ element: AXUIElement) -> CGRect? {
        var rangeValue: CFTypeRef?
        let rangeStatus = AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeValue
        )
        guard rangeStatus == .success, let rangeValue,
            CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else { return nil }

        var boundsValue: CFTypeRef?
        let boundsStatus = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsValue
        )
        guard boundsStatus == .success, let boundsValue,
            CFGetTypeID(boundsValue) == AXValueGetTypeID()
        else { return nil }

        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect) else { return nil }
        return rect.width > 0 ? rect : nil
    }

    /// Last resort when an app does not expose its selection: ask the app to
    /// copy it, then put the user's clipboard back exactly as it was.
    private static func copySelection() -> String? {
        let pasteboard = NSPasteboard.general
        let saved = Clipboard.snapshot()
        let previousChangeCount = pasteboard.changeCount

        Clipboard.sendCommandC()

        let deadline = Date().addingTimeInterval(0.25)
        while pasteboard.changeCount == previousChangeCount, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.008)
        }

        let text = pasteboard.string(forType: .string)
        Clipboard.restore(saved)
        return text
    }
}
