import Foundation

/// Headless check: `Glint.app/Contents/MacOS/Glint --selftest`.
/// Proves the app's networking and the gateway's contract agree, without
/// needing a selection, a window, or a human.
enum Diagnostics {
    static func run() async -> Int32 {
        let defaults = UserDefaults.standard
        let rawBase = defaults.string(forKey: "glint.baseURL") ?? "http://127.0.0.1:8787"
        let token = defaults.string(forKey: "glint.token") ?? ""

        var base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base) else {
            print("FAIL  invalid base URL: \(rawBase)")
            return 2
        }
        let client = APIClient(baseURL: url, token: token)
        print("glint selftest → \(url.absoluteString)")

        let health = await client.health()
        print(
            "health  reachable=\(health.reachable) ready=\(health.ready) "
                + "version=\(health.version) model=\(health.model) tts=\(health.tts)"
        )
        guard health.reachable else {
            print("FAIL  gateway unreachable")
            return 1
        }
        guard health.ready else {
            print("FAIL  gateway up but model not ready")
            return 1
        }

        do {
            let caps = try await client.capabilities()
            print(
                "caps    actions=\(caps.actions.joined(separator: ",")) "
                    + "tts=\(caps.tts) model=\(caps.model) limit=\(caps.maxInputChars)"
            )
        } catch {
            print("FAIL  capabilities: \(error.localizedDescription)")
            return 1
        }

        let sample = "The quick brown fox jumps over the lazy dog."
        var answer = ""
        var deltas = 0
        do {
            for try await event in client.run(.translate, text: sample, target: "zh-Hans") {
                switch event.type {
                case "delta":
                    deltas += 1
                case "done":
                    answer = event.text ?? ""
                case "error":
                    print("FAIL  stream: \(event.error?.code ?? "?") \(event.error?.message ?? "")")
                    return 1
                default:
                    continue
                }
            }
        } catch {
            print("FAIL  translate: \(error.localizedDescription)")
            return 1
        }

        print("stream  \(deltas) deltas, \(answer.count) chars")
        print("result  \(answer)")
        guard !answer.isEmpty else {
            print("FAIL  empty answer")
            return 1
        }
        print("OK")
        return 0
    }
}
