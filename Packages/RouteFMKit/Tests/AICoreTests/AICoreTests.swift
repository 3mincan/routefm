import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AICore

/// A temporary folder tree: `photos/a.jpg`, `photos/b.jpg`, `notes.txt`, plus a symlink pointing outside.
struct Sandbox {
    let root: URL
    let outside: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "AICoreTests-\(UUID().uuidString)")
        root = base.appending(path: "scope")
        outside = base.appending(path: "outside")
        try FileManager.default.createDirectory(at: root.appending(path: "photos"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: root.appending(path: "photos/a.jpg"))
        try Data("b".utf8).write(to: root.appending(path: "photos/b.jpg"))
        try Data("n".utf8).write(to: root.appending(path: "notes.txt"))
        try Data("secret".utf8).write(to: outside.appending(path: "secret.txt"))
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: outside)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: path).path)
    }
}

@Suite struct PlanValidatorTests {
    @Test func keepsEverythingInsideTheFolder() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let plan = PlanValidator(scope: sandbox.root, permissions: AIPermissions()).validate(PlanResponse(status: .plan, message: "x", operations: [
            .init(action: .trash, path: "../outside/secret.txt"),
            .init(action: .trash, path: "/etc/hosts"),
            .init(action: .trash, path: "~/Documents"),
            .init(action: .trash, path: "link/secret.txt"),
            .init(action: .move, path: "notes.txt", destination: "../outside"),
            .init(action: .trash, path: ""),
            .init(action: .rename, path: "notes.txt", newName: "../escape.txt"),
        ]))
        #expect(plan.steps.isEmpty)
        #expect(plan.rejected.count == 7)
    }

    @Test func acceptsAValidPlanAndRespectsPermissions() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let response = PlanResponse(status: .plan, message: "Organize", operations: [
            .init(action: .createFolder, path: "Text"),
            .init(action: .move, path: "notes.txt", destination: "Text"),
            .init(action: .rename, path: "photos/a.jpg", newName: "Beach.jpg"),
            .init(action: .trash, path: "photos/b.jpg"),
            .init(action: .trash, path: "photos/b.jpg"),
            .init(action: .trash, path: "missing.jpg"),
        ])
        let plan = PlanValidator(scope: sandbox.root, permissions: AIPermissions()).validate(response)
        #expect(plan.steps.count == 4)
        #expect(plan.rejected.count == 2)

        let noTrash = PlanValidator(scope: sandbox.root, permissions: AIPermissions(moveToTrash: false)).validate(response)
        #expect(!noTrash.steps.contains { if case .moveToTrash = $0.operation { true } else { false } })
    }
}

@Suite struct PlanExecutorTests {
    @Test func appliesAndUndoesAPlan() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let trashFolder = sandbox.outside.appending(path: "Trash")
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let executor = PlanExecutor { url in
            let destination = trashFolder.appending(path: url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        let plan = PlanValidator(scope: sandbox.root, permissions: AIPermissions()).validate(PlanResponse(status: .plan, message: "", operations: [
            .init(action: .createFolder, path: "Text"),
            .init(action: .move, path: "notes.txt", destination: "Text"),
            .init(action: .rename, path: "photos/a.jpg", newName: "Beach.jpg"),
            .init(action: .trash, path: "photos/b.jpg"),
        ]))

        let result = await executor.apply(plan.steps)
        #expect(result.failures.isEmpty)
        #expect(result.appliedCount == 4)
        #expect(sandbox.exists("Text/notes.txt") && sandbox.exists("photos/Beach.jpg") && !sandbox.exists("photos/b.jpg"))

        let undoFailures = await executor.undo(result.undoSteps)
        #expect(undoFailures.isEmpty)
        #expect(sandbox.exists("notes.txt") && sandbox.exists("photos/a.jpg") && sandbox.exists("photos/b.jpg"))
        #expect(!sandbox.exists("Text") && !sandbox.exists("photos/Beach.jpg"))
    }
}

@Suite struct SimilarImageTests {
    @Test func clustersNearbyVectors() {
        let vectors: [[Float]] = [[0, 0], [0.1, 0], [5, 5], [5.1, 5], [9, 0], [0.2, 0]]
        #expect(SimilarImageFinder.cluster(vectors, threshold: 0.5) == [[0, 1, 5], [2, 3]])
    }

    @Test func prefersLargerAndOriginalCopies() {
        let url = { (name: String) in URL(filePath: "/tmp/\(name)") }
        let ranked = SimilarImageFinder.rankedBestFirst([
            .init(url: url("small.jpg"), pixelCount: 100, fileSize: 900, date: nil),
            .init(url: url("copy.jpg"), pixelCount: 400, fileSize: 500, date: Date(timeIntervalSince1970: 20)),
            .init(url: url("original.jpg"), pixelCount: 400, fileSize: 500, date: Date(timeIntervalSince1970: 10)),
            .init(url: url("big.jpg"), pixelCount: 400, fileSize: 800, date: nil),
        ])
        #expect(ranked.map(\.url.lastPathComponent) == ["big.jpg", "original.jpg", "copy.jpg", "small.jpg"])
    }

    @Test func findsDuplicatePhotosWithVision() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Similar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Self.writeImage(folder.appending(path: "sunset.png"), size: 256, stripes: false)
        try Self.writeImage(folder.appending(path: "sunset small.png"), size: 128, stripes: false)
        try Self.writeImage(folder.appending(path: "stripes.png"), size: 256, stripes: true)

        let groups = try await SimilarImageFinder().groups(in: try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
        #expect(groups.count == 1)
        #expect(groups.first?.keep.lastPathComponent == "sunset.png")
        #expect(groups.first?.extras.map(\.lastPathComponent) == ["sunset small.png"])
    }

    static func writeImage(_ url: URL, size: Int, stripes: Bool) throws {
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let s = CGFloat(size)
        if stripes {
            for i in 0 ..< 16 {
                context.setFillColor(i.isMultiple(of: 2) ? CGColor(red: 0, green: 0.6, blue: 0.2, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: CGFloat(i) * s / 16, y: 0, width: s / 16, height: s))
            }
        } else {
            context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0.1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: s, height: s))
            context.setFillColor(CGColor(red: 0.2, green: 0.1, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: s, height: s * 0.4))
            context.setFillColor(CGColor(red: 1, green: 0.9, blue: 0.3, alpha: 1))
            context.fillEllipse(in: CGRect(x: s * 0.35, y: s * 0.45, width: s * 0.3, height: s * 0.3))
        }
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}

@Suite struct ProviderWireFormatTests {
    @Test func schemaIsValidJSON() throws {
        let schema = try #require(PlanResponse.jsonSchemaObject as? [String: Any])
        #expect(schema["additionalProperties"] as? Bool == false)
    }

    @Test func anthropicRequestUsesStructuredOutputsAndFallbacks() throws {
        let request = try AnthropicPlanningModel(apiKey: "k", model: "claude-opus-5-5").request(system: "s", prompt: "p")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "k")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(body["model"] as? String == "claude-opus-5-5")
        #expect(body["fallbacks"] as? String == "default")
        let output = try #require(body["output_config"] as? [String: Any])
        #expect(output["effort"] as? String == "medium")
        #expect((output["format"] as? [String: Any])?["type"] as? String == "json_schema")

        let haiku = try AnthropicPlanningModel(apiKey: "k", model: "claude-haiku-5-5").request(system: "s", prompt: "p")
        #expect(haiku.value(forHTTPHeaderField: "anthropic-beta") == nil)
    }

    @Test func anthropicResponsesAreParsed() throws {
        let plan = #"{"status":"refused","message":"Only files here.","analysis":[],"operations":[]}"#
        let ok = try JSONSerialization.data(withJSONObject: [
            "stop_reason": "end_turn",
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": plan]],
        ])
        #expect(try AnthropicPlanningModel.parse(data: ok, status: 200) == PlanResponse(status: .refused, message: "Only files here."))

        let refusal = try JSONSerialization.data(withJSONObject: ["stop_reason": "refusal", "content": []])
        #expect(throws: AIError.refusedByModel) { try AnthropicPlanningModel.parse(data: refusal, status: 200) }
        let unauthorized = try JSONSerialization.data(withJSONObject: ["error": ["message": "invalid x-api-key"]])
        #expect(throws: AIError.unauthorized) { try AnthropicPlanningModel.parse(data: unauthorized, status: 401) }
    }

    @Test func openAIResponsesAreParsed() throws {
        let plan = #"{"status":"plan","message":"m","analysis":[],"operations":[{"action":"trash","path":"a","destination":"","new_name":"","reason":"dup"}]}"#
        let ok = try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": ["content": plan]]]])
        #expect(try OpenAIPlanningModel.parse(data: ok, status: 200).operations == [.init(action: .trash, path: "a", reason: "dup")])
        let request = try OpenAIPlanningModel(baseURL: URL(string: "http://localhost:11434/v1")!, apiKey: nil, model: "llama").request(system: "s", prompt: "p")
        #expect(request.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "authorization") == nil)
    }
}

@Suite struct FileAssistantTests {
    /// Replays canned answers and records the prompts it was given.
    final class ScriptedModel: PlanningModel, @unchecked Sendable {
        var answers: [PlanResponse]
        var prompts: [String] = []
        let inventoryLimit: Int
        init(_ answers: [PlanResponse], inventoryLimit: Int = 100) {
            self.answers = answers
            self.inventoryLimit = inventoryLimit
        }
        func respond(system: String, prompt: String) async throws -> PlanResponse {
            prompts.append(prompt)
            return answers.removeFirst()
        }
    }

    @Test func refusesOffTopicRequests() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let model = ScriptedModel([PlanResponse(status: .refused, message: "I can only organize files in this folder.")])
        guard case .refused(let message) = try await FileAssistant(model: model, permissions: .init()).run("write me a poem", in: sandbox.root) else {
            Issue.record("expected refusal")
            return
        }
        #expect(message.contains("only organize"))
        #expect(model.prompts[0].contains("notes.txt"))
    }

    @Test func runsSimilarImageAnalysisWhenAsked() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try SimilarImageTests.writeImage(sandbox.root.appending(path: "photos/a.jpg"), size: 256, stripes: false)
        try SimilarImageTests.writeImage(sandbox.root.appending(path: "photos/b.jpg"), size: 128, stripes: false)
        let model = ScriptedModel([
            PlanResponse(status: .needsAnalysis, message: "", analysis: [.similarImages]),
            PlanResponse(status: .plan, message: "Remove 1 duplicate", operations: [.init(action: .trash, path: "photos/b.jpg", reason: "duplicate")]),
        ])
        let outcome = try await FileAssistant(model: model, permissions: .init(includeSubfolders: true)).run("delete duplicate photos", in: sandbox.root)
        guard case .plan(let plan) = outcome else {
            Issue.record("expected a plan")
            return
        }
        #expect(plan.steps.map(\.operation) == [.moveToTrash(sandbox.root.appending(path: "photos/b.jpg").standardizedFileURL.resolvingSymlinksInPath())])
        #expect(model.prompts[1].contains("Group 1: keep photos/a.jpg; others: photos/b.jpg"))
    }
}

@Suite struct CatalogAssistantTests {
    let items = [
        CatalogAssistant.Item(id: "p1", name: "IMG_1.HEIC", contentType: .heic, size: 3_000, date: Date(timeIntervalSince1970: 300), duration: nil, pixelCount: 12),
        CatalogAssistant.Item(id: "v1", name: "IMG_2.MOV", contentType: .quickTimeMovie, size: 9_000, date: Date(timeIntervalSince1970: 200), duration: 12, pixelCount: 8),
        CatalogAssistant.Item(id: "p2", name: "IMG_3.HEIC", contentType: .heic, size: 2_000, date: Date(timeIntervalSince1970: 100), duration: nil, pixelCount: 12),
    ]

    @Test func onlyCopiesKnownItemsInLibraryOrder() async throws {
        let model = FileAssistantTests.ScriptedModel([PlanResponse(status: .plan, message: "Copy videos", operations: [
            .init(action: .copy, path: "p2", reason: "old"),
            .init(action: .copy, path: "v1", reason: "video"),
            .init(action: .copy, path: "v1"),
            .init(action: .trash, path: "p1"),
            .init(action: .copy, path: "../../etc/passwd"),
        ])])
        let outcome = try await CatalogAssistant(model: model).run("copy stuff", items: items, destinationName: "Desktop") { _ in nil }
        guard case .plan(let summary, let chosen, _, let rejected) = outcome else {
            Issue.record("expected a copy plan")
            return
        }
        #expect(summary == "Copy videos")
        #expect(chosen.map(\.id) == ["v1", "p2"])
        #expect(rejected.count == 2)
        #expect(chosen.map(\.reason) == ["video", "old"])
        #expect(model.prompts[0].contains("v1\tIMG_2.MOV\tcom.apple.quicktime-movie\t9000"))
    }

    @Test func restrictsToTheSelection() async throws {
        let model = FileAssistantTests.ScriptedModel([PlanResponse(status: .plan, message: "", operations: [
            .init(action: .copy, path: "p1"), .init(action: .copy, path: "v1"),
        ])])
        guard case .plan(_, let chosen, _, _) = try await CatalogAssistant(model: model)
            .run("copy these", items: items, selection: ["v1"], destinationName: "Desktop", thumbnail: { _ in nil }) else {
            Issue.record("expected a copy plan")
            return
        }
        #expect(chosen.map(\.id) == ["v1"])
        #expect(!model.prompts[0].contains("IMG_1.HEIC"))
    }
}

@Suite struct ShowRequestTests {
    @Test func selectHighlightsWithoutChangingAnything() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let model = FileAssistantTests.ScriptedModel([PlanResponse(status: .plan, message: "Here they are", operations: [
            .init(action: .select, path: "photos/a.jpg"),
            .init(action: .select, path: "../outside/secret.txt"),
        ])])
        guard case .plan(let plan) = try await FileAssistant(model: model, permissions: .init(moveToTrash: false)).run("show photos", in: sandbox.root) else {
            Issue.record("expected a plan")
            return
        }
        #expect(plan.steps.isEmpty)
        #expect(plan.highlighted.map(\.lastPathComponent) == ["a.jpg"])
        #expect(plan.rejected.count == 1)
    }

    /// "find the similar photos and show me": a model that keeps asking for analysis still gets an answer.
    @Test func showsSimilarPhotosWhenTheModelAsksTwice() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try SimilarImageTests.writeImage(sandbox.root.appending(path: "photos/a.jpg"), size: 256, stripes: false)
        try SimilarImageTests.writeImage(sandbox.root.appending(path: "photos/b.jpg"), size: 128, stripes: false)
        let model = FileAssistantTests.ScriptedModel([
            PlanResponse(status: .needsAnalysis, message: "", analysis: [.similarImages]),
            PlanResponse(status: .needsAnalysis, message: "", analysis: [.similarImages]),
        ])
        let outcome = try await FileAssistant(model: model, permissions: .init(includeSubfolders: true))
            .run("find the similar photos and show me", in: sandbox.root)
        guard case .plan(let plan) = outcome else {
            Issue.record("expected a plan")
            return
        }
        #expect(plan.summary == "Found 1 groups of similar photos.")
        #expect(plan.highlighted.map(\.lastPathComponent) == ["a.jpg", "b.jpg"])
        #expect(model.prompts[1].contains("never \"needs_analysis\""))
    }
}

@Suite struct ProviderSetupTests {
    @Test func responsesAPIRequestAndReply() throws {
        let request = try OpenAIResponsesPlanningModel(baseURL: URL(string: "https://api.openai.com/v1")!, apiKey: "k", model: "m")
            .request(system: "s", prompt: "p")
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(body["instructions"] as? String == "s")
        #expect(((body["text"] as? [String: Any])?["format"] as? [String: Any])?["type"] as? String == "json_schema")

        let plan = #"{"status":"refused","message":"no","analysis":[],"operations":[]}"#
        let reply = try JSONSerialization.data(withJSONObject: ["status": "completed", "output": [
            ["type": "reasoning", "summary": []],
            ["type": "message", "content": [["type": "output_text", "text": plan]]],
        ]])
        #expect(try OpenAIResponsesPlanningModel.parse(data: reply, status: 200).message == "no")
        let refusal = try JSONSerialization.data(withJSONObject: ["output": [["type": "message", "content": [["type": "refusal", "refusal": "x"]]]]])
        #expect(throws: AIError.refusedByModel) { try OpenAIResponsesPlanningModel.parse(data: refusal, status: 200) }
    }

    @Test func parsesModelLists() throws {
        let anthropic = try JSONSerialization.data(withJSONObject: [
            "data": [["id": "claude-opus-5-5", "display_name": "Claude Opus 5.5"]], "has_more": true, "last_id": "claude-opus-5-5",
        ])
        let page = try ModelCatalog.parse(data: anthropic, status: 200, format: .messages)
        #expect(page.models == [.init(id: "claude-opus-5-5", name: "Claude Opus 5.5")])
        #expect(page.nextAfter == "claude-opus-5-5")

        let openAI = try JSONSerialization.data(withJSONObject: ["data": [["id": "text-embedding-3"], ["id": "gpt-b"], ["id": "gpt-a"], ["id": "tts-1"]]])
        #expect(try ModelCatalog.parse(data: openAI, status: 200, format: .responses).models.map(\.id) == ["gpt-a", "gpt-b"])
        #expect(throws: AIError.unauthorized) { try ModelCatalog.parse(data: Data(), status: 401, format: .chatCompletions) }
    }

    @Test func buildsTheRightClient() throws {
        #expect(AIProvider(stored: "openAICompatible") == .custom)
        #expect(throws: AIError.missingAPIKey) {
            try PlanningModels.make(provider: .anthropic, format: .messages, baseURL: "https://api.anthropic.com/v1", model: "m", apiKey: nil)
        }
        #expect(throws: AIError.missingModel) {
            try PlanningModels.make(provider: .custom, format: .chatCompletions, baseURL: "http://localhost:11434/v1", model: "", apiKey: nil)
        }
        #expect(try PlanningModels.make(provider: .custom, format: .responses, baseURL: "http://localhost:1234/v1", model: "m", apiKey: nil) is OpenAIResponsesPlanningModel)
        // Refusal fallbacks are an Anthropic feature: never sent to a third-party /messages endpoint.
        let proxy = try AnthropicPlanningModel(baseURL: URL(string: "https://proxy.example/v1")!, apiKey: "k", model: "claude-opus-5-5").request(system: "s", prompt: "p")
        #expect(proxy.url?.absoluteString == "https://proxy.example/v1/messages")
        #expect(proxy.value(forHTTPHeaderField: "anthropic-beta") == nil)
    }
}

@Suite struct RemoteAssistantTests {
    let items = [
        RemoteAssistant.Item(path: "/srv/photos/a.jpg", name: "a.jpg", isDirectory: false, size: 10, modified: nil),
        RemoteAssistant.Item(path: "/srv/photos/b.jpg", name: "b.jpg", isDirectory: false, size: 20, modified: nil),
        RemoteAssistant.Item(path: "/srv/photos/old", name: "old", isDirectory: true, size: nil, modified: nil),
    ]

    @Test func validatesAgainstTheListing() {
        let assistant = RemoteAssistant(model: FileAssistantTests.ScriptedModel([]), permissions: .init())
        let plan = assistant.validate(PlanResponse(status: .plan, message: "m", operations: [
            .init(action: .createFolder, path: "/srv/photos/2024"),
            .init(action: .move, path: "/srv/photos/a.jpg", destination: "/srv/photos/2024"),
            .init(action: .rename, path: "/srv/photos/b.jpg", newName: "beach.jpg"),
            .init(action: .trash, path: "/srv/photos/old"),
            .init(action: .select, path: "/srv/photos/b.jpg"),
            .init(action: .trash, path: "/etc/passwd"),
            .init(action: .createFolder, path: "/srv/../../tmp/x"),
            .init(action: .move, path: "/srv/photos/old", destination: "/elsewhere"),
            .init(action: .copy, path: "/srv/photos/a.jpg"),
        ]), folder: "/srv/photos", items: items)
        #expect(plan.steps.map(\.operation) == [
            .createFolder(path: "/srv/photos/2024"),
            .move(path: "/srv/photos/a.jpg", toFolder: "/srv/photos/2024"),
            .rename(path: "/srv/photos/b.jpg", newName: "beach.jpg"),
            .delete(path: "/srv/photos/old"),
        ])
        #expect(plan.selected == ["/srv/photos/b.jpg"])
        #expect(plan.rejected.count == 4)
    }

    @Test func respectsPermissionsAndS3Keys() {
        let s3Items = [RemoteAssistant.Item(path: "trip/a.jpg", name: "a.jpg", isDirectory: false, size: 1, modified: nil),
                       RemoteAssistant.Item(path: "trip/day1/", name: "day1", isDirectory: true, size: nil, modified: nil)]
        let assistant = RemoteAssistant(model: FileAssistantTests.ScriptedModel([]), permissions: .init(moveToTrash: false))
        let plan = assistant.validate(PlanResponse(status: .plan, message: "", operations: [
            .init(action: .move, path: "trip/a.jpg", destination: "trip/day1/"),
            .init(action: .trash, path: "trip/a.jpg"),
        ]), folder: "trip/", items: s3Items)
        #expect(plan.steps.map(\.operation) == [.move(path: "trip/a.jpg", toFolder: "trip/day1")])
        #expect(plan.rejected.count == 1)
    }
}
