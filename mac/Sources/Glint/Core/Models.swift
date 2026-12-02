import Foundation

enum Action: String, CaseIterable, Identifiable, Sendable {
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
    let model: String
    let maxInputChars: Int
    let stub: Bool?

    var isStub: Bool { stub ?? false }

    enum CodingKeys: String, CodingKey {
        case actions, tts, model
        case maxInputChars = "max_input_chars"
        case stub
    }

    static let fallback = Capabilities(
        actions: Action.allCases.map(\.rawValue),
        tts: false,
        model: "unknown",
        maxInputChars: 4000,
        stub: nil
    )
}

struct StreamEvent: Decodable, Sendable {
    let type: String
    let text: String?
    let error: APIErrorBody?
}

struct APIErrorBody: Decodable, Sendable {
    let code: String
    let message: String
}

struct APIError: Error, LocalizedError, Sendable {
    let code: String
    let message: String

    var errorDescription: String? { message }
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
}
