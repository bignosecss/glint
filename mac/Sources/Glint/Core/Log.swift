import Foundation
import os

/// Unified logging, so `log stream --predicate 'subsystem == "app.glint"'`
/// shows exactly what the panel is doing without a debug build.
enum Log {
    private static let logger = Logger(subsystem: "app.glint", category: "panel")

    static func debug(_ message: String) {
        logger.debug("\(message, privacy: .public)")
    }

    static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }
}
