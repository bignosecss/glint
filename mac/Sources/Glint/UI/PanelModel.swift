import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class PanelModel {
    enum Phase: Equatable {
        case idle
        case running(Action)
        case done(Action)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var selection: String = ""
    private(set) var result: String = ""
    private(set) var errorText: String?
    private(set) var lastLatencyMS: Int?
    private(set) var capabilities: Capabilities = .fallback
    private(set) var action: Action = .translate
    /// Filled in by the view; the window follows it.
    private var height = PanelHeightState()
    var contentHeight: CGFloat { height.contentHeight }
    /// The panel is being used to explain that Accessibility is missing.
    private(set) var needsPermission = false
    /// The current result has already been written into the selection. The
    /// panel stays open after a write, so a second press must not insert the
    /// same text again — the clipboard fallback appends at the caret.
    private(set) var didReplace = false

    var hasResult: Bool {
        switch phase {
        case .idle: false
        default: true
        }
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    /// Replacing is allowed only for a finished result. A running stream is
    /// half a sentence; a failed one can still hold the partial text that was
    /// streamed before the error. Writing either would overwrite the selection
    /// with a fragment and then lock the control to its confirmation.
    var canReplace: Bool {
        if case .done = phase { return !didReplace }
        return false
    }

    /// Called when the panel's content size changed and the window should follow.
    var requestResize: (() -> Void)?
    /// Set by the controller so the view's ✕ actually hides the window.
    var requestDismiss: (() -> Void)?
    /// One frame of a drag on the blank background. The controller reads the
    /// pointer and keeps the starting origin, so it does not depend on the
    /// gesture's translation, which shrinks as the window follows.
    var dragWindow: (() -> Void)?
    /// The drag finished; the next one starts from wherever the window is now.
    var endWindowDrag: (() -> Void)?

    let speech = SpeechService()
    private let settings: AppSettings
    private var task: Task<Void, Never>?
    private var lastResize = Date.distantPast

    init(settings: AppSettings) {
        self.settings = settings
    }

    func presentToolbar(for selection: TextSelection) {
        task?.cancel()
        speech.stop()
        self.selection = selection.trimmed
        action = settings.defaultAction
        result = ""
        errorText = nil
        lastLatencyMS = nil
        phase = .idle
        needsPermission = false
        didReplace = false
        // Start from the toolbar's own height, not the previous result's. The
        // view re-measures and reports any real difference; zero here would
        // make the controller fall back to a stale fitting size instead.
        height.present()
        requestResize?()
        refreshCapabilities()
    }

    /// Called by the view whenever SwiftUI has laid out a new content height.
    func measure(height measured: CGFloat) {
        if height.measure(measured, hasResult: hasResult) {
            requestResize?()
        }
    }

    func refreshCapabilities() {
        guard let client = settings.client() else { return }
        Task { [weak self] in
            guard let caps = try? await client.capabilities() else { return }
            self?.capabilities = caps
        }
    }

    func run(_ action: Action) {
        guard !selection.isEmpty else { return }
        self.action = action
        task?.cancel()
        speech.stop()

        guard let client = settings.client() else {
            fail("服务器地址无效，请在设置里检查")
            return
        }
        guard selection.count <= capabilities.maxInputChars else {
            fail("选中的文字有 \(selection.count) 字，超过了 \(capabilities.maxInputChars) 字的上限")
            return
        }

        result = ""
        errorText = nil
        lastLatencyMS = nil
        didReplace = false
        phase = .running(action)
        requestResize?()

        let started = Date()
        task = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in client.run(
                    action, text: selection, target: settings.targetLang
                ) {
                    if Task.isCancelled { return }
                    switch event.type {
                    case "delta":
                        if let text = event.text {
                            result += text
                            throttleResize()
                        }
                    case "done":
                        if let text = event.text, !text.isEmpty { result = text }
                        lastLatencyMS = Int(Date().timeIntervalSince(started) * 1000)
                        phase = .done(action)
                        requestResize?()
                    case "error":
                        fail(event.error?.message ?? "生成失败")
                        return
                    default:
                        continue
                    }
                }
                if case .running = phase {
                    lastLatencyMS = Int(Date().timeIntervalSince(started) * 1000)
                    phase = .done(action)
                    requestResize?()
                }
            } catch {
                if Task.isCancelled { return }
                fail(error.localizedDescription)
            }
        }
    }

    func retry() {
        run(action)
    }

    /// The result header's back control: drop the result and return to the
    /// action toolbar with the same selection, so another action can run
    /// without re-selecting. Cancelling first matters while a stream is still
    /// arriving; otherwise its remaining deltas would refill `result` after
    /// the toolbar reappears.
    func back() {
        task?.cancel()
        task = nil
        speech.stop()
        phase = .idle
        needsPermission = false
        errorText = nil
        result = ""
        lastLatencyMS = nil
        didReplace = false
        height.present()
        requestResize?()
    }

    func speakSelection() {
        speech.speak(selection, settings: settings, client: settings.client())
    }

    /// Shown instead of a silent beep: the user granted something, but not for
    /// this build. Say so, and make the fix one click away.
    func presentPermissionNotice() {
        task?.cancel()
        speech.stop()
        needsPermission = true
        selection = ""
        result = ""
        errorText = "需要「辅助功能」权限才能读取选中的文字。\n在三设置中勾选 Glint 后，直接再试一次即可，不用重启。"
        lastLatencyMS = nil
        phase = .failed("permission")
        height.present()
        requestResize?()
    }

    func openPermissionSettings() {
        SelectionReader.requestTrust()
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Render a canned result. Used by `--panel-demo` so the panel can be
    /// screenshotted without a live model.
    func preview(_ text: String, action: Action, latencyMS: Int) {
        self.action = action
        result = text
        errorText = nil
        lastLatencyMS = latencyMS
        phase = .done(action)
    }

    func copyResult() {
        Clipboard.write(result.isEmpty ? selection : result)
    }

    func replace() {
        // Only a finished result may be written. `.running` is half a sentence
        // and `.failed` can still hold the partial text streamed before the
        // error; either would replace the selection with a fragment and then
        // lock the control to its confirmation.
        guard canReplace else { return }
        let payload = result.isEmpty ? selection : result
        guard !payload.isEmpty else { return }
        didReplace = true
        // Defer: if this runs inside an accessibility action (VoiceOver, or our
        // own UI test pressing the button through AX), a nested synchronous AX
        // call deadlocks the main thread. One runloop turn later is enough.
        DispatchQueue.main.async {
            _ = SelectionReader.write(payload)
        }
        // Deliberately does not close: the user may want to hear the result
        // after writing it back, and the panel is nonactivating, so it keeps
        // the source app frontmost while the speech control stays available.
        // Escape and an outside click still dismiss.
    }

    func speakResult() {
        speech.speak(
            result.isEmpty ? selection : result,
            settings: settings,
            client: settings.client()
        )
    }

    func stopSpeaking() {
        speech.stop()
    }

    /// The ✕ button: clear the panel and take it off screen.
    func close() {
        reset()
        requestDismiss?()
    }

    /// Drop all in-flight work and return to the empty toolbar state. The
    /// controller calls this when dismissing from a click or Escape, so it must
    /// not call back into the controller.
    func reset() {
        task?.cancel()
        task = nil
        speech.stop()
        phase = .idle
        needsPermission = false
        errorText = nil
        result = ""
        didReplace = false
        // The next presentation starts from the compact toolbar height.
        height.reset()
    }

    private func fail(_ message: String) {
        errorText = message
        phase = .failed(message)
        requestResize?()
    }

    /// Coalesce layout passes: token streams arrive faster than a window resize
    /// is worth doing.
    private func throttleResize() {
        let now = Date()
        guard now.timeIntervalSince(lastResize) > 0.08 else { return }
        lastResize = now
        requestResize?()
    }
}
