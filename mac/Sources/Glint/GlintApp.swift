import AppKit

@main
enum GlintApp {
    /// `NSApplication.delegate` is weak; this keeps the delegate alive for the
    /// lifetime of the process.
    @MainActor private static let delegate = AppDelegate()

    /// Synchronous entry point on purpose. An `async main` can run before the
    /// main thread owns the run loop, and AppKit then has no window server
    /// connection: the app runs, creates windows, and draws nothing.
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            Task.detached(priority: .userInitiated) {
                exit(await Diagnostics.run())
            }
            dispatchMain()
        }

        let application = NSApplication.shared

        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
