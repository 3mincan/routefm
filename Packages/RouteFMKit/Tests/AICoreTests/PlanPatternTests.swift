import Foundation
import Testing
@testable import AICore

/// Patterns ("*.dmg") let one line of a plan cover a whole kind of file, including items the model
/// was not shown; the selection is a hint, not the request's scope.
@Suite struct PlanPatternTests {
    /// A Downloads-like folder: screenshots, installers, a document and an existing folder.
    private func downloads() throws -> Sandbox {
        let sandbox = try Sandbox()
        for name in ["Screenshot 2026-11-01 at 10.00.png", "Screenshot 2026-11-02 at 11.00.png", "setup.dmg", "Tool.PKG", "report.pdf"] {
            try Data("x".utf8).write(to: sandbox.root.appending(path: name))
        }
        try FileManager.default.createDirectory(at: sandbox.root.appending(path: "Installers"), withIntermediateDirectories: true)
        return sandbox
    }

    @Test func movesEveryMatchingItemAndSkipsWhatAPatternCannotMove() throws {
        let sandbox = try downloads()
        defer { sandbox.remove() }
        let plan = PlanValidator(scope: sandbox.root, permissions: AIPermissions()).validate(PlanResponse(status: .plan, message: "Tidy", operations: [
            .init(action: .createFolder, path: "Screenshots"),
            .init(action: .move, path: "Screenshot*.png", destination: "Screenshots"),
            .init(action: .move, path: "*.dmg", destination: "Installers"),
            .init(action: .move, path: "*.pkg", destination: "Installers"),
            // Matches the Installers folder itself, items already moved above and a link leading
            // outside the folder: all skipped quietly.
            .init(action: .move, path: "*", destination: "Installers"),
            .init(action: .trash, path: "*.zip"),
        ]))
        let moved = plan.steps.compactMap { step -> String? in
            if case .move(let from, let to) = step.operation { return "\(from.lastPathComponent)→\(to.lastPathComponent)" }
            return nil
        }
        #expect(moved.contains("Screenshot 2026-11-01 at 10.00.png→Screenshots"))
        #expect(moved.contains("Screenshot 2026-11-02 at 11.00.png→Screenshots"))
        #expect(moved.contains("setup.dmg→Installers"))
        #expect(moved.contains("Tool.PKG→Installers")) // case-insensitive
        #expect(moved.contains("report.pdf→Installers"))
        #expect(!moved.contains { $0.hasPrefix("Installers→") || $0.hasPrefix("link→") })
        // "*.zip" matched nothing, but the rest of the plan did: not worth a warning.
        #expect(plan.rejected.isEmpty)
        let nothing = PlanValidator(scope: sandbox.root, permissions: AIPermissions())
            .validate(PlanResponse(status: .plan, message: "x", operations: [.init(action: .trash, path: "*.zip")]))
        #expect(nothing.rejected == ["trash “*.zip”: no items match"])
        #expect(nothing.unmatchedPatterns == ["*.zip"])
        #expect(plan.unmatchedPatterns == ["*.zip"])
    }

    @Test func patternsStayInsideTheFolderAndOnlyForSafeActions() throws {
        let sandbox = try downloads()
        defer { sandbox.remove() }
        let plan = PlanValidator(scope: sandbox.root, permissions: AIPermissions()).validate(PlanResponse(status: .plan, message: "x", operations: [
            .init(action: .trash, path: "../outside/*"),
            .init(action: .rename, path: "*.png", newName: "a.png"),
        ]))
        #expect(plan.steps.isEmpty)
        #expect(plan.rejected.count == 2)
    }

    @Test func selectionIsAHintAndTheListingSummarizesWhatDoesNotFit() async throws {
        let sandbox = try downloads()
        defer { sandbox.remove() }
        let model = FileAssistantTests.ScriptedModel([PlanResponse(status: .plan, message: "ok")], inventoryLimit: 3)
        _ = try await FileAssistant(model: model, permissions: .init())
            .run("tidy up", in: sandbox.root, selection: [sandbox.root.appending(path: "Installers")])
        let prompt = model.prompts[0]
        #expect(prompt.contains("apply the request to these only if it refers to them"))
        #expect(prompt.contains("(more items not listed) Whole folder: 9 items"))
        #expect(prompt.contains("2 png"))
        #expect(!prompt.contains("public."))
    }
}
