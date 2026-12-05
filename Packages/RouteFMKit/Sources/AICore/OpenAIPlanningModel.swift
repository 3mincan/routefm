import Foundation

/// Any server speaking the OpenAI Chat Completions API (OpenAI, Ollama, LM Studio, …),
/// asked for `PlanResponse.jsonSchema` via `response_format`.
public struct OpenAIPlanningModel: PlanningModel {
    let baseURL: URL
    let apiKey: String?
    let model: String
    let session: URLSession

    public var inventoryLimit: Int { 1500 }

    public init(baseURL: URL, apiKey: String?, model: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.session = session
    }

    public func respond(system: String, prompt: String) async throws -> PlanResponse {
        let (data, response) = try await session.data(for: request(system: system, prompt: prompt))
        return try Self.parse(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    func request(system: String, prompt: String) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": prompt],
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": ["name": "file_plan", "strict": true, "schema": PlanResponse.jsonSchemaObject],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func parse(data: Data, status: Int) throws -> PlanResponse {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? "Unknown error"
            switch status {
            case 401, 403: throw AIError.unauthorized
            case 429: throw AIError.rateLimited
            default: throw AIError.server(status: status, message: message)
            }
        }
        let choice = (json?["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        if let refusal = message?["refusal"] as? String, !refusal.isEmpty { throw AIError.refusedByModel }
        if choice?["finish_reason"] as? String == "length" { throw AIError.truncated }
        guard let content = message?["content"] as? String,
              let plan = try? JSONDecoder().decode(PlanResponse.self, from: Data(content.utf8)) else {
            throw AIError.malformedResponse
        }
        return plan
    }
}
