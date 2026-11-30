import AppKit
import CoreGraphics

enum Clipboard {
    static func write(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func read() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    /// Snapshot the pasteboard so a synthetic copy/paste does not destroy it.
    static func snapshot() -> [NSPasteboardItem] {
        NSPasteboard.general.pasteboardItems?.compactMap { $0.copy() as? NSPasteboardItem } ?? []
    }

    static func restore(_ items: [NSPasteboardItem]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        pasteboard.writeObjects(items)
    }

    static func sendCommandC() {
        send(keyCode: 0x08)
    }

    static func sendCommandV() {
        send(keyCode: 0x09)
    }

    private static func send(keyCode: CGKeyCode) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
