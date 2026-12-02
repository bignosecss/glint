import Foundation

/// The decisions inside `SelectionReader.read`, kept pure so the
/// refuse-secure-before-clipboard and wake/retry order can be tested without
/// Accessibility or a pasteboard.
enum SelectionReadPolicy {
    enum AXOutcome: Equatable {
        case selection
        case secureField
        case none
    }

    enum FirstStep: Equatable {
        case deliver
        case stop
        case wakeAndRetry
    }

    enum SecondStep: Equatable {
        case deliver
        case stop
        case clipboard
    }

    static func firstStep(after outcome: AXOutcome, isTrusted: Bool) -> FirstStep {
        switch outcome {
        case .selection: return .deliver
        case .secureField: return .stop
        case .none: return isTrusted ? .wakeAndRetry : .stop
        }
    }

    /// A secure field stops here even when the clipboard fallback is on: a
    /// password must never reach the pasteboard or the panel.
    static func secondStep(
        after outcome: AXOutcome, allowClipboardFallback: Bool, isTrusted: Bool
    ) -> SecondStep {
        switch outcome {
        case .selection: return .deliver
        case .secureField: return .stop
        case .none:
            return allowClipboardFallback && isTrusted ? .clipboard : .stop
        }
    }
}
