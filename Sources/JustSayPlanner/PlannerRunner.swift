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
    public static func plan(_ utterance: String, elements: [UIElementInfo], menuItems: [UIElementInfo] = [],
                            appName: String?, using backend: any PlannerBackend,
                            timeout: Duration = .seconds(6)) async throws -> Result {
        let clock = ContinuousClock()
        let start = clock.now
        let user = Planner.userPrompt(utterance: utterance, elements: elements, menuItems: menuItems, appName: appName)
        let raw = try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await backend.complete(system: Planner.systemPrompt, user: user, grammar: Planner.gbnf) }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw TimedOut()
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
        return Result(outcome: Planner.parse(raw, offered: elements, menuItems: menuItems), raw: raw,
                      latency: clock.now - start)
    }
}
