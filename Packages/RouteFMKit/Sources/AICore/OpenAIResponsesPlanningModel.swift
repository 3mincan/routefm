import Foundation

/// OpenAI's Responses API (`POST /responses`), asked for `PlanResponse.jsonSchema` via `text.format`.
public struct OpenAIResponsesPlanningModel: PlanningModel {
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
        var request = URLRequest(url: baseURL.appending(path: "responses"))
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "instructions": system,
            "input": prompt,
            "text": ["format": ["type": "json_schema", "name": "file_plan", "strict": true, "schema": PlanResponse.jsonSchemaObject]],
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
        if json?["status"] as? String == "incomplete" { throw AIError.truncated }
        let parts = (json?["output"] as? [[String: Any]] ?? [])
            .filter { $0["type"] as? String == "message" }
            .flatMap { $0["content"] as? [[String: Any]] ?? [] }
        if parts.contains(where: { $0["type"] as? String == "refusal" }) { throw AIError.refusedByModel }
        guard let text = parts.first(where: { $0["type"] as? String == "output_text" })?["text"] as? String,
              let plan = try? JSONDecoder().decode(PlanResponse.self, from: Data(text.utf8)) else {
            throw AIError.malformedResponse
        }
        return plan
    }
}
