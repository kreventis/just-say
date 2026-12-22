import Foundation
import JustSayCore

/// Runs one request through a backend and the planner contract.
public enum PlannerRunner {
    public struct Result: Sendable {
        public var outcome: Planner.Outcome
        public var raw: String
        public var latency: Duration
    }

    public struct TimedOut: LocalizedError {
        public var errorDescription: String? { "The local model took too long." }
    }

    /// - Parameter timeout: past this the request is abandoned and never acted on.
    /// - Parameter history: what earlier steps of this request did.
    public static func plan(_ utterance: String, elements: [UIElementInfo], menuItems: [UIElementInfo] = [],
                            appName: String?, history: [String] = [], using backend: any PlannerBackend,
                            timeout: Duration = .seconds(6)) async throws -> Result {
        let clock = ContinuousClock()
        let start = clock.now
        // Full lists first; if the model's context is too small (long menus), half of each.
        var sizes = [(Planner.maxElements, Planner.maxMenuItems), (Planner.maxElements / 2, Planner.maxMenuItems / 3)]
        while true {
            let (elementCount, menuCount) = sizes.removeFirst()
            let offeredElements = Array(elements.prefix(elementCount))
            let offeredMenus = Array(menuItems.prefix(menuCount))
            let user = Planner.userPrompt(utterance: utterance, elements: offeredElements, menuItems: offeredMenus,
                                          appName: appName, history: history)
            do {
                let raw = try await withTimeout(timeout - (clock.now - start)) {
                    try await backend.complete(system: history.isEmpty ? Planner.systemPrompt : Planner.laterStepPrompt,
                                               user: user, grammar: Planner.gbnf)
                }
                return Result(outcome: Planner.parse(raw, offered: offeredElements, menuItems: offeredMenus), raw: raw,
                              latency: clock.now - start)
            } catch is PlannerPromptTooLong where !sizes.isEmpty {
                continue
            }
        }
    }

    private static func withTimeout(_ timeout: Duration,
                                    _ work: @escaping @Sendable () async throws -> String) async throws -> String {
        guard timeout > .zero else { throw TimedOut() }
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw TimedOut()
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}
