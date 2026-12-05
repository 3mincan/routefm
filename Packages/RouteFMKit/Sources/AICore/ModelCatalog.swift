import Foundation

/// Lists the models an endpoint offers (`GET /models`), so Settings can offer a picker instead of a text field.
public enum ModelCatalog {
    public struct Model: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
    }

    public static func models(format: APIFormat, baseURL: String, apiKey: String?, session: URLSession = .shared) async throws -> [Model] {
        guard let base = URL(string: baseURL.trimmingCharacters(in: .whitespaces)), base.scheme?.hasPrefix("http") == true else {
            throw AIError.invalidBaseURL
        }
        var models: [Model] = []
        var after: String?
        repeat {
            var request = URLRequest(url: base.appending(path: "models"))
            request.timeoutInterval = 30
            if format == .messages {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
                components.queryItems = [URLQueryItem(name: "limit", value: "1000")] + (after.map { [URLQueryItem(name: "after_id", value: $0)] } ?? [])
                request.url = components.url
            } else if let apiKey, !apiKey.isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization")
            }
            let (data, response) = try await session.data(for: request)
            let page = try parse(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, format: format)
            models += page.models
            after = page.nextAfter
        } while after != nil
        return models
    }

    static func parse(data: Data, status: Int, format: APIFormat) throws -> (models: [Model], nextAfter: String?) {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            switch status {
            case 401, 403: throw AIError.unauthorized
            case 429: throw AIError.rateLimited
            default:
                let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? "Could not list models"
                throw AIError.server(status: status, message: message)
            }
        }
        let entries = json?["data"] as? [[String: Any]] ?? []
        var models = entries.compactMap { entry -> Model? in
            guard let id = entry["id"] as? String else { return nil }
            return Model(id: id, name: entry["display_name"] as? String ?? id)
        }
        if format != .messages {
            // OpenAI-style lists include embedding, speech and image models that cannot answer a plan.
            let excluded = ["embedding", "tts", "whisper", "dall-e", "moderation", "transcribe", "realtime", "audio", "image", "search"]
            models.removeAll { model in excluded.contains { model.id.localizedCaseInsensitiveContains($0) } }
            models.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        }
        let hasMore = json?["has_more"] as? Bool ?? false
        return (models, hasMore ? json?["last_id"] as? String : nil)
    }
}
