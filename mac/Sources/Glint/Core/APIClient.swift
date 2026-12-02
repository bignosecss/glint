import Foundation

/// One HTTP surface for the gateway. Deliberately `Sendable` and stateless
/// apart from its session, so a request can outlive the panel that started it.
struct APIClient: Sendable {
    let baseURL: URL
    let token: String

    private static let decoder = JSONDecoder()

    init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    private func request(_ path: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func session() -> URLSession {
        URLSession(configuration: Self.sessionConfiguration())
    }

    static func sessionConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 180
        config.waitsForConnectivity = false
        // The gateway is a private address (Tailscale or LAN). A system HTTP
        // proxy can resolve neither its MagicDNS name nor the CGNAT range and
        // answers 502, so this session connects directly instead of inheriting
        // the proxy. Only gateway traffic uses it; nothing else is affected.
        config.connectionProxyDictionary = [:]
        config.httpAdditionalHeaders = ["User-Agent": "Glint/0.1 (macOS)"]
        return config
    }

    // MARK: - Probes

    func health() async -> HealthSnapshot {
        async let ready = probe(path: "readyz")
        async let version = probe(path: "version")
        let (readyValue, versionValue) = await (ready, version)
        let payload = versionValue.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let dict = payload as? [String: Any] ?? [:]
        return HealthSnapshot(
            reachable: readyValue != nil || versionValue != nil,
            ready: readyValue != nil,
            version: dict["version"] as? String ?? "-",
            model: dict["llm_model"] as? String ?? "-",
            tts: (dict["tts_mode"] as? String ?? "none") != "none"
        )
    }

    private func probe(path: String) async -> Data? {
        do {
            let (data, response) = try await session().data(for: request(path))
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode)
            else { return nil }
            return data
        } catch {
            return nil
        }
    }

    func capabilities() async throws -> Capabilities {
        let (data, response) = try await session().data(for: request("v1/capabilities"))
        try Self.validate(response, data: data)
        return try Self.decoder.decode(Capabilities.self, from: data)
    }

    // MARK: - Actions

    func run(
        _ action: Action,
        text: String,
        target: String,
        depth: String = "brief"
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = request("v1/\(action.rawValue)", method: "POST")
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = try JSONSerialization.data(
                        withJSONObject: Self.body(
                            action: action, text: text, target: target, depth: depth
                        )
                    )

                    let (bytes, response) = try await session().bytes(for: req)
                    guard let http = response as? HTTPURLResponse else {
                        throw APIError(code: "transport", message: "无响应")
                    }
                    guard http.statusCode < 400 else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 4096 { break }
                        }
                        throw Self.decodeError(data, status: http.statusCode)
                    }

                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard !payload.isEmpty,
                            let data = payload.data(using: .utf8),
                            let event = try? Self.decoder.decode(StreamEvent.self, from: data)
                        else { continue }
                        continuation.yield(event)
                        if event.type == "done" || event.type == "error" { break }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func body(
        action: Action, text: String, target: String, depth: String
    ) -> [String: Any] {
        switch action {
        case .translate:
            return ["text": text, "stream": true, "target": target]
        case .explain:
            return ["text": text, "stream": true, "depth": depth, "lang": target]
        case .rewrite:
            return ["text": text, "stream": true, "intent": "grammar"]
        }
    }

    // MARK: - Speech

    func speech(_ text: String, voice: String? = nil) async throws -> Data {
        var req = request("v1/tts", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = ["text": text, "format": "wav", "speed": 1.0]
        if let voice { payload["voice"] = voice }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session().data(for: req)
        try Self.validate(response, data: data)
        return data
    }

    // MARK: - Errors

    private static func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError(code: "transport", message: "无响应")
        }
        guard http.statusCode < 400 else {
            throw decodeError(data, status: http.statusCode)
        }
    }

    private static func decodeError(_ data: Data, status: Int) -> APIError {
        if let envelope = try? decoder.decode(ErrorEnvelope.self, from: data) {
            return APIError(code: envelope.error.code, message: envelope.error.message)
        }
        return APIError(code: "http_\(status)", message: "服务器返回 \(status)")
    }

    private struct ErrorEnvelope: Decodable {
        let error: APIErrorBody
    }
}
