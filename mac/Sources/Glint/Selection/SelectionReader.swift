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
    /// The focused element's frame, also in AX coordinates. Chromium reports
    /// this even while it refuses to report the selected range's bounds, so it
    /// names the screen the selection lives on when `axRect` is nil.
    let elementFrame: CGRect?
    /// Cocoa screen point of the interaction that produced the selection. It
    /// is the panel's anchor when `axRect` is nil, so a pointer that drifts
    /// during the read's retry window cannot carry the panel elsewhere.
    let fallbackPoint: CGPoint?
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

    static func read(
        allowClipboardFallback: Bool,
        at fallbackPoint: CGPoint? = nil
    ) -> TextSelection? {
        let first = readFromAccessibility(at: fallbackPoint)
        switch SelectionReadPolicy.firstStep(after: outcome(first), isTrusted: isTrusted) {
        case .deliver:
            guard case .selection(let selection) = first else { return nil }
            return selection
        case .stop:
            return nil
        case .wakeAndRetry:
            break
        }

        // Chromium and Electron keep their web-content AX tree dormant until an
        // assistive client touches the application element. Without this nudge
        // the system-wide focused element is `kAXErrorNoValue`, so selecting
        // text in T3 Code, Chrome or any Electron app would never show a panel
        // until some other tool happened to wake accessibility up.
        activateFocusedApplication()
        let second = readFromAccessibility(at: fallbackPoint)
        switch SelectionReadPolicy.secondStep(
            after: outcome(second),
            allowClipboardFallback: allowClipboardFallback,
            isTrusted: isTrusted
        ) {
        case .deliver:
            guard case .selection(let selection) = second else { return nil }
            return selection
        case .stop:
            return nil
        case .clipboard:
            break
        }

        guard let text = copySelection(), !text.isEmpty else { return nil }
        return TextSelection(
            text: text,
            axRect: nil,
            elementFrame: nil,
            fallbackPoint: fallbackPoint,
            source: .clipboard
        )
    }

    private enum AXRead {
        case selection(TextSelection)
        case secureField
        case none
    }

    private static func outcome(_ read: AXRead) -> SelectionReadPolicy.AXOutcome {
        switch read {
        case .selection: return .selection
        case .secureField: return .secureField
        case .none: return .none
        }
    }

    private static func readFromAccessibility(at fallbackPoint: CGPoint?) -> AXRead {
        guard let element = focusedElement() else { return .none }
        // A secure field is refused before any read, including the clipboard
        // fallback: never let a password reach the panel or the pasteboard.
        guard !isSecure(element) else { return .secureField }
        guard let text = stringAttribute(element, kAXSelectedTextAttribute), !text.isEmpty
        else { return .none }
        return .selection(
            TextSelection(
                text: text,
                axRect: selectionRect(element),
                elementFrame: elementFrame(element),
                fallbackPoint: fallbackPoint,
                source: .accessibility
            )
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
        SecureFieldRule.isSecure(
            role: stringAttribute(element, kAXRoleAttribute),
            subrole: stringAttribute(element, kAXSubroleAttribute)
        )
    }

    /// The element's frame in AX coordinates. Unlike `AXBoundsForRange`,
    /// Chromium answers this in its lazy accessibility mode, which is the mode
    /// a selection toolbar sees.
    private static func elementFrame(_ element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXPositionAttribute as CFString, &positionValue
        ) == .success,
            AXUIElementCopyAttributeValue(
                element, kAXSizeAttribute as CFString, &sizeValue
            ) == .success,
            let positionValue, let sizeValue,
            CFGetTypeID(positionValue) == AXValueGetTypeID(),
            CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
            AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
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
