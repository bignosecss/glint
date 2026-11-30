import Foundation
import Observation

/// User-visible preferences. Small enough to keep in `UserDefaults`; big
/// enough to deserve one owner instead of scattered defaults reads.
@MainActor
@Observable
final class AppSettings {
    private enum Key {
        static let baseURL = "glint.baseURL"
        static let token = "glint.token"
        static let target = "glint.target"
        static let defaultAction = "glint.defaultAction"
        static let autoShow = "glint.autoShowOnSelection"
        static let serverTTS = "glint.useServerTTS"
        static let clipboardFallback = "glint.clipboardFallback"
        static let panelWidth = "glint.panelWidth"
    }

    private static let defaults = UserDefaults.standard

    var baseURL: String {
        didSet { Self.defaults.set(baseURL, forKey: Key.baseURL) }
    }

    var token: String {
        didSet { Self.defaults.set(token, forKey: Key.token) }
    }

    var targetLang: String {
        didSet { Self.defaults.set(targetLang, forKey: Key.target) }
    }

    var defaultAction: Action {
        didSet { Self.defaults.set(defaultAction.rawValue, forKey: Key.defaultAction) }
    }

    var autoShowOnSelection: Bool {
        didSet { Self.defaults.set(autoShowOnSelection, forKey: Key.autoShow) }
    }

    var useServerTTS: Bool {
        didSet { Self.defaults.set(useServerTTS, forKey: Key.serverTTS) }
    }

    /// Off by default: reading the clipboard is a privacy-adjacent fallback.
    var clipboardFallback: Bool {
        didSet { Self.defaults.set(clipboardFallback, forKey: Key.clipboardFallback) }
    }

    var panelWidth: Double {
        didSet { Self.defaults.set(panelWidth, forKey: Key.panelWidth) }
    }

    init() {
        let d = Self.defaults
        baseURL = d.string(forKey: Key.baseURL) ?? "http://127.0.0.1:8787"
        token = d.string(forKey: Key.token) ?? ""
        targetLang = d.string(forKey: Key.target) ?? "zh-Hans"
        defaultAction =
            Action(rawValue: d.string(forKey: Key.defaultAction) ?? "") ?? .translate
        autoShowOnSelection = d.object(forKey: Key.autoShow) as? Bool ?? true
        useServerTTS = d.object(forKey: Key.serverTTS) as? Bool ?? true
        clipboardFallback = d.object(forKey: Key.clipboardFallback) as? Bool ?? false
        panelWidth = d.object(forKey: Key.panelWidth) as? Double ?? 440
    }

    var normalizedBaseURL: URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.contains("://") { raw = "http://" + raw }
        while raw.hasSuffix("/") { raw.removeLast() }
        return URL(string: raw)
    }

    func client() -> APIClient? {
        guard let url = normalizedBaseURL else { return nil }
        return APIClient(baseURL: url, token: token)
    }
}
