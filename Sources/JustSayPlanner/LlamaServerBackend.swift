import Foundation
import JustSayCore

/// Talks to a llama.cpp `llama-server` running on this Mac, through its OpenAI-compatible
/// chat endpoint, with the planner's GBNF grammar so every answer parses.
///
///     llama-server -m Qwen3.5-4B-Q4_K_M.gguf --port 8080
///
/// Only loopback addresses are accepted: Just Say never sends a request off the machine.
public struct LlamaServerBackend: PlannerBackend {
    public let baseURL: URL
    public var name: String { "llama.cpp server at \(baseURL.host() ?? "?"):\(baseURL.port ?? 80)" }
    public var timeout: TimeInterval = 10
    public var maxTokens = 48

    public struct NotLocal: LocalizedError {
        public let url: URL
        public var errorDescription: String? { "\(url.absoluteString) isn’t on this Mac. Just Say only talks to local models." }
    }

    public struct BadResponse: LocalizedError {
        public let detail: String
        public var errorDescription: String? { "The local model server answered unexpectedly: \(detail)" }
    }

    public init(baseURL: URL) throws {
        guard LocalEndpoint.isLoopback(baseURL) else { throw NotLocal(url: baseURL) }
        self.baseURL = baseURL
    }

    private struct Request: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        struct TemplateOptions: Encodable { let enable_thinking: Bool }
        let messages: [Message]
        let temperature: Double
        let max_tokens: Int
        let grammar: String
        let cache_prompt: Bool
        let chat_template_kwargs: TemplateOptions
    }

    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }

    public func complete(system: String, user: String, grammar: String) async throws -> String {
        var request = URLRequest(url: baseURL.appending(path: "v1/chat/completions"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(
            messages: [.init(role: "system", content: system), .init(role: "user", content: user)],
            temperature: 0,
            max_tokens: maxTokens,
            grammar: grammar,
            // Keeps the system prompt's KV cache warm between requests.
            cache_prompt: true,
            // Voice can't wait for a reasoning trace.
            chat_template_kwargs: .init(enable_thinking: false)))

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw BadResponse(detail: "HTTP \(status) \(String(decoding: data.prefix(200), as: UTF8.self))")
        }
        guard let content = try JSONDecoder().decode(Response.self, from: data).choices.first?.message.content else {
            throw BadResponse(detail: "no content")
        }
        return content
    }
}

/// Runs one request through a backend and the planner contract.
public enum PlannerRunner {
    public struct Result: Sendable {
        public var outcome: Planner.Outcome
        public var raw: String
        public var latency: Duration
    }

    public static func plan(_ utterance: String, elements: [UIElementInfo], appName: String?,
                            using backend: any PlannerBackend) async throws -> Result {
        let clock = ContinuousClock()
        let start = clock.now
        let raw = try await backend.complete(system: Planner.systemPrompt,
                                             user: Planner.userPrompt(utterance: utterance, elements: elements, appName: appName),
                                             grammar: Planner.gbnf)
        return Result(outcome: Planner.parse(raw, offered: elements), raw: raw, latency: clock.now - start)
    }
}
