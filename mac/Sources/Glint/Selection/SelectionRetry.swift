import Foundation

/// The retry budget for the first AX read in a cold Chromium/Electron app.
/// Attempt 0 is the debounced read; each failed attempt schedules the next at
/// `delay(afterAttempt:)` until `maxAttempts`. A found selection stops the
/// loop, and the monitor's generation stops it when a new click arrives.
struct SelectionRetry: Equatable {
    let retries: Int
    let initialDelay: TimeInterval
    let retryDelay: TimeInterval

    static let standard = SelectionRetry(retries: 6, initialDelay: 0.12, retryDelay: 0.07)

    var maxAttempts: Int { retries + 1 }

    func delay(afterAttempt attempt: Int) -> TimeInterval {
        attempt == 0 ? initialDelay : retryDelay
    }

    func nextAttempt(after attempt: Int, found: Bool) -> Int? {
        guard !found, attempt + 1 < maxAttempts else { return nil }
        return attempt + 1
    }
}
