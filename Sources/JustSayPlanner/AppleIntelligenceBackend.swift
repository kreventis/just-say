import Foundation
import FoundationModels
import JustSayCore

/// Apple's on-device foundation model (Apple Intelligence) as the planner: already on the
/// Mac, nothing to download, and it never leaves the device.
///
/// Output is constrained with a generation schema that mirrors the planner's GBNF, so the
/// answer always has the right shape; `Planner.parse` still checks every value.
@available(macOS 26.0, *)
public struct AppleIntelligenceBackend: PlannerBackend {
    public var name: String { "Apple on-device model" }

    public init() {}

    /// Whether Apple Intelligence is turned on and its model is ready on this Mac.
    public static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Why it isn't available, in plain words, for the menu.
    public static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let reason): return String(describing: reason)
        }
    }

    /// Loads the model ahead of the first request, e.g. when the talk key goes down.
    public static func prewarm() {
        LanguageModelSession(instructions: Planner.systemPrompt).prewarm()
    }

    public func complete(system: String, user: String, grammar: String) async throws -> String {
        let session = LanguageModelSession(instructions: system)
        do {
            let response = try await session.respond(to: user, schema: Self.schema,
                                                     options: Self.options)
            return response.content.jsonString
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            throw PlannerPromptTooLong()
        }
    }

    /// Temperature 0 keeps answers repeatable. (The sampling-mode argument was renamed between
    /// SDKs, from `sampling:` to `samplingMode:`, so it is left out to build with both.)
    private static let options = GenerationOptions(temperature: 0)

    private static let schema: GenerationSchema = {
        let verb = DynamicGenerationSchema(name: "Verb", anyOf: [
            "click", "double_click", "right_click", "type", "press", "scroll", "open", "window", "done", "none",
        ])
        let direction = DynamicGenerationSchema(name: "Direction", anyOf: ["up", "down", "left", "right"])
        let windowAction = DynamicGenerationSchema(name: "WindowAction", anyOf: WindowAction.allCases.map(\.rawValue))
        let action = DynamicGenerationSchema(name: "Action", description: "One action on the Mac", properties: [
            .init(name: "a", description: "What to do", schema: verb),
            .init(name: "id", description: "Element or menu command number, for clicks",
                  schema: DynamicGenerationSchema(type: Int.self), isOptional: true),
            .init(name: "text", description: "Text to type, only the user's own words",
                  schema: DynamicGenerationSchema(type: String.self), isOptional: true),
            .init(name: "keys", description: "Keys to press, e.g. cmd shift t",
                  schema: DynamicGenerationSchema(type: String.self), isOptional: true),
            .init(name: "dir", schema: direction, isOptional: true),
            .init(name: "app", description: "App name to open", schema: DynamicGenerationSchema(type: String.self), isOptional: true),
            .init(name: "do", description: "Window action", schema: windowAction, isOptional: true),
        ])
        // The schema is fixed and known to be valid.
        return try! GenerationSchema(root: action, dependencies: [])
    }()
}
