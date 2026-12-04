import AppKit
import Carbon.HIToolbox

/// Carbon hot keys. Venerable, but still the only way to register a system-wide
/// shortcut without asking for Input Monitoring on top of Accessibility.
@MainActor
final class HotKeyCenter {
    struct Shortcut: Sendable {
        let keyCode: UInt32
        let modifiers: UInt32
        let label: String
        let keyEquivalent: String

        var menuModifiers: NSEvent.ModifierFlags {
            Self.menuModifiers(forCarbon: modifiers)
        }

        /// The menu reads its modifier mask from the same bits Carbon registers,
        /// so the advertised chord's modifiers cannot drift from the installed
        /// one. `keyEquivalent` is the glyph the menu shows; the hot key itself
        /// is still the physical `keyCode`. Pure so `make test-swift` can hold
        /// it still.
        static func menuModifiers(forCarbon carbon: UInt32) -> NSEvent.ModifierFlags {
            var flags: NSEvent.ModifierFlags = []
            if carbon & UInt32(controlKey) != 0 { flags.insert(.control) }
            if carbon & UInt32(optionKey) != 0 { flags.insert(.option) }
            if carbon & UInt32(shiftKey) != 0 { flags.insert(.shift) }
            if carbon & UInt32(cmdKey) != 0 { flags.insert(.command) }
            return flags
        }
    }

    static let translate = Shortcut(
        keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | optionKey),
        label: "⌃⌥T", keyEquivalent: "t"
    )
    static let explain = Shortcut(
        keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(controlKey | optionKey),
        label: "⌃⌥E", keyEquivalent: "e"
    )
    static let readAloud = Shortcut(
        keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey),
        label: "⌃⌥R", keyEquivalent: "r"
    )

    private var handlers: [UInt32: () -> Void] = [:]
    private var references: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var nextID: UInt32 = 1

    /// Hot key ids that failed to register, surfaced in Settings and --selfcheck.
    private(set) var failed: Set<String> = []

    var registeredCount: Int { references.count }

    init() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return noErr }
                let center = Unmanaged<HotKeyCenter>.fromOpaque(context)
                    .takeUnretainedValue()
                center.fire(hotKeyID.id)
                return noErr
            },
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    @discardableResult
    func register(_ shortcut: Shortcut, handler: @escaping () -> Void) -> Bool {
        let id = nextID
        nextID += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x474C_4E54), id: id)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else {
            failed.insert(shortcut.label)
            Log.error("hot key \(shortcut.label) could not be registered (\(status))")
            return false
        }
        references.append(reference)
        handlers[id] = handler
        return true
    }

    private func fire(_ id: UInt32) {
        handlers[id]?()
    }

    deinit {
        for reference in references {
            UnregisterEventHotKey(reference)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }
}
