import Foundation

enum Action: String, CaseIterable, Identifiable, Codable, Sendable {
    case translate
    case explain
    case rewrite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .translate: "翻译"
        case .explain: "解释"
        case .rewrite: "修正"
        }
    }

    var symbol: String {
        switch self {
        case .translate: "character.book.closed"
        case .explain: "text.magnifyingglass"
        case .rewrite: "wand.and.stars"
        }
    }

    var placeholder: String {
        switch self {
        case .translate: "正在翻译…"
        case .explain: "正在理解这段话…"
        case .rewrite: "正在检查语法…"
        }
    }
}

struct Capabilities: Decodable, Sendable {
    let actions: [String]
    let tts: Bool
    let ttsName: String
    let model: String
    let defaultTarget: String
    let targetLangs: [String]
    let maxInputChars: Int
    let stub: Bool?

    var isStub: Bool { stub ?? false }

    enum CodingKeys: String, CodingKey {
        case actions, tts, model
        case ttsName = "tts_name"
        case defaultTarget = "default_target"
        case targetLangs = "target_langs"
        case maxInputChars = "max_input_chars"
        case stub
    }

    static let fallback = Capabilities(
        actions: Action.allCases.map(\.rawValue),
        tts: false,
        ttsName: "none",
        model: "unknown",
        defaultTarget: "zh-Hans",
        targetLangs: ["zh-Hans", "zh-Hant", "en", "ja"],
        maxInputChars: 4000,
        stub: nil
    )
}

struct StreamEvent: Decodable, Sendable {
    let type: String
    let text: String?
    let requestId: String?
    let error: APIErrorBody?

    enum CodingKeys: String, CodingKey {
        case type, text, error
        case requestId = "request_id"
    }
}

struct APIErrorBody: Decodable, Sendable {
    let code: String
    let message: String
}

struct APIError: Error, LocalizedError, Sendable {
    let code: String
    let message: String

    var errorDescription: String? { message }

    static func transport(_ error: Error) -> APIError {
        APIError(code: "transport", message: error.localizedDescription)
    }
}

/// Server-side status, resolved once at launch and refreshed on demand.
struct HealthSnapshot: Sendable {
    var reachable: Bool
    var ready: Bool
    var version: String
    var model: String
    var tts: Bool

    static let unknown = HealthSnapshot(
        reachable: false, ready: false, version: "-", model: "-", tts: false
    )
}

enum LanguageCatalog {
    static let names: [(code: String, label: String)] = [
        ("zh-Hans", "简体中文"),
        ("zh-Hant", "繁體中文"),
        ("en", "English"),
        ("ja", "日本語"),
        ("ko", "한국어"),
        ("fr", "Français"),
        ("de", "Deutsch"),
        ("es", "Español")
    ]

    static func label(for code: String) -> String {
        names.first { $0.code == code }?.label ?? code
    }
}
