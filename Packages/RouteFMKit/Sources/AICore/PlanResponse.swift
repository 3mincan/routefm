import Foundation

/// The JSON every provider must return (constrained with structured outputs where supported).
/// Paths are relative to the folder the command runs in.
public struct PlanResponse: Codable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable {
        case plan
        /// The model needs local analysis results before it can plan.
        case needsAnalysis = "needs_analysis"
        /// The request is not about organizing files in this folder.
        case refused
    }

    public enum Analysis: String, Codable, Sendable {
        case similarImages = "similar_images"
    }

    public enum Action: String, Codable, Sendable {
        case createFolder = "create_folder"
        case move
        case rename
        case trash
        /// Phone items only: copy into the destination folder on the Mac.
        case copy
        /// Highlight items in the pane to show them to the user; changes nothing.
        case select
    }

    public struct Operation: Codable, Hashable, Sendable {
        public let action: Action
        public let path: String
        /// Folder to move into (`move` only, otherwise empty).
        public let destination: String
        /// New file name (`rename` only, otherwise empty).
        public let newName: String
        public let reason: String

        public init(action: Action, path: String, destination: String = "", newName: String = "", reason: String = "") {
            self.action = action
            self.path = path
            self.destination = destination
            self.newName = newName
            self.reason = reason
        }

        enum CodingKeys: String, CodingKey {
            case action, path, destination
            case newName = "new_name"
            case reason
        }
    }

    public let status: Status
    /// Plan summary or refusal reason, in the user's language.
    public let message: String
    public let analysis: [Analysis]
    public let operations: [Operation]

    public init(status: Status, message: String, analysis: [Analysis] = [], operations: [Operation] = []) {
        self.status = status
        self.message = message
        self.analysis = analysis
        self.operations = operations
    }

    /// JSON Schema for structured outputs (all objects closed, every property required).
    public static let jsonSchema = """
    {
      "type": "object",
      "additionalProperties": false,
      "required": ["status", "message", "analysis", "operations"],
      "properties": {
        "status": {"type": "string", "enum": ["plan", "needs_analysis", "refused"]},
        "message": {"type": "string"},
        "analysis": {"type": "array", "items": {"type": "string", "enum": ["similar_images"]}},
        "operations": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["action", "path", "destination", "new_name", "reason"],
            "properties": {
              "action": {"type": "string", "enum": ["create_folder", "move", "rename", "trash", "copy", "select"]},
              "path": {"type": "string"},
              "destination": {"type": "string"},
              "new_name": {"type": "string"},
              "reason": {"type": "string"}
            }
          }
        }
      }
    }
    """

    static var jsonSchemaObject: Any {
        // The literal above is valid JSON (covered by tests).
        (try? JSONSerialization.jsonObject(with: Data(jsonSchema.utf8))) ?? [:]
    }
}
