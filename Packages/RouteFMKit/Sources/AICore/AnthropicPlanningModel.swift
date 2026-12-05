import Foundation

/// Claude via the Messages API (raw HTTP: there is no official Swift SDK), or another endpoint
/// speaking it. The answer is constrained to `PlanResponse.jsonSchema` with structured outputs.
public struct AnthropicPlanningModel: PlanningModel {
    public static let officialBaseURL = URL(string: "https://api.anthropic.com/v1")!

    let baseURL: URL
    let apiKey: String
    let model: String
    let session: URLSession

    public var inventoryLimit: Int { 3000 }

    public init(baseURL: URL = officialBaseURL, apiKey: String, model: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.session = session
    }

    /// Models that accept server-side refusal fallbacks (`fallbacks: "default"`).
    static let fallbackModels: Set<String> = ["claude-fable-5-1", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5"]

    public func respond(system: String, prompt: String) async throws -> PlanResponse {
        let (data, response) = try await session.data(for: request(system: system, prompt: prompt))
        return try Self.parse(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    func request(system: String, prompt: String) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: "messages"))
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": system,
            "messages": [["role": "user", "content": prompt]],
            "output_config": [
                // Planning file moves is routine work; medium keeps it quick and inexpensive.
                "effort": "medium",
                "format": ["type": "json_schema", "schema": PlanResponse.jsonSchemaObject],
            ],
        ]
        if baseURL.host() == Self.officialBaseURL.host(), Self.fallbackModels.contains(model) {
            // On a safety-classifier decline, the API retries on a fallback model in the same call.
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func parse(data: Data, status: Int) throws -> PlanResponse {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? "Unknown error"
            switch status {
            case 401, 403: throw AIError.unauthorized
            case 429, 529: throw AIError.rateLimited
            default: throw AIError.server(status: status, message: message)
            }
        }
        switch json?["stop_reason"] as? String {
        case "refusal": throw AIError.refusedByModel
        case "max_tokens": throw AIError.truncated
        default: break
        }
        let blocks = json?["content"] as? [[String: Any]] ?? []
        guard let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            throw AIError.malformedResponse
        }
        do {
            return try JSONDecoder().decode(PlanResponse.self, from: Data(text.utf8))
        } catch {
            throw AIError.malformedResponse
        }
    }
}
