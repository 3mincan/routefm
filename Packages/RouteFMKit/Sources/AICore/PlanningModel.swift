import Foundation

/// A language model that answers with a `PlanResponse`.
public protocol PlanningModel: Sendable {
    /// How many folder entries fit comfortably in this model's context.
    var inventoryLimit: Int { get }
    func respond(system: String, prompt: String) async throws -> PlanResponse
}

public enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case anthropic
    case openAI
    /// Any other endpoint: the user picks the base URL and API format.
    case custom

    public var id: Self { self }

    /// Reads a stored value, mapping names used by earlier versions.
    public init?(stored: String) {
        self.init(rawValue: stored == "openAICompatible" ? "custom" : stored)
    }

    public var displayName: String {
        switch self {
        case .anthropic: "Claude"
        case .openAI: "OpenAI"
        case .custom: String(localized: "Other…")
        }
    }

    public var needsAPIKey: Bool { self == .anthropic || self == .openAI }

    /// Used until the user picks a model.
    public static let anthropicDefaultModel = "claude-opus-5-5"

    /// Fixed endpoint for the built-in providers (`custom` is configured by the user).
    public var defaultEndpoint: (baseURL: String, format: APIFormat)? {
        switch self {
        case .anthropic: ("https://api.anthropic.com/v1", .messages)
        case .openAI: ("https://api.openai.com/v1", .responses)
        case .custom: nil
        }
    }
}

/// The wire format an endpoint speaks.
public enum APIFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Anthropic Messages API.
    case messages
    /// OpenAI Chat Completions (also Ollama, LM Studio, OpenRouter, …).
    case chatCompletions
    /// OpenAI Responses API.
    case responses

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .messages: "/messages (Anthropic)"
        case .chatCompletions: String(localized: "/chat/completions (OpenAI-compatible)")
        case .responses: "/responses (OpenAI)"
        }
    }
}

public enum AIError: LocalizedError, Equatable {
    case missingAPIKey
    case missingModel
    case invalidBaseURL
    case unauthorized
    case rateLimited
    case server(status: Int, message: String)
    case refusedByModel
    case truncated
    case malformedResponse
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey: String(localized: "Add an API key in Settings › AI.")
        case .missingModel: String(localized: "Choose a model in Settings › AI.")
        case .invalidBaseURL: String(localized: "The base URL in Settings › AI is not valid.")
        case .unauthorized: String(localized: "The API key was rejected. Check it in Settings › AI.")
        case .rateLimited: String(localized: "The AI provider is busy (rate limited). Try again in a moment.")
        case .server(let status, let message): String(localized: "The AI provider returned an error (\(status)): \(message)")
        case .refusedByModel: String(localized: "The AI declined this request.")
        case .truncated: String(localized: "The AI's answer was cut off. Try a narrower request or a smaller folder.")
        case .malformedResponse: String(localized: "The AI's answer could not be read. Try again.")
        case .unavailable(let reason): reason
        }
    }
}

extension PlanningModel {
    /// A cheap round-trip used by Settings › AI › Test Connection.
    public func testConnection() async throws {
        _ = try await respond(
            system: "Reply with status \"refused\", the message \"ok\" and no operations.",
            prompt: "Connection test."
        )
    }
}

public enum PlanningModels {
    public static func make(provider: AIProvider, format: APIFormat, baseURL: String, model: String, apiKey: String?) throws -> any PlanningModel {
        if provider.needsAPIKey, apiKey?.isEmpty ?? true { throw AIError.missingAPIKey }
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces)), url.scheme?.hasPrefix("http") == true else {
            throw AIError.invalidBaseURL
        }
        guard !model.isEmpty else { throw AIError.missingModel }
        switch format {
        case .messages: return AnthropicPlanningModel(baseURL: url, apiKey: apiKey ?? "", model: model)
        case .chatCompletions: return OpenAIPlanningModel(baseURL: url, apiKey: apiKey, model: model)
        case .responses: return OpenAIResponsesPlanningModel(baseURL: url, apiKey: apiKey, model: model)
        }
    }
}
