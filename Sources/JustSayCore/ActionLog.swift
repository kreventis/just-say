import Foundation

/// One line of the local action log: what was said, what Just Say decided, and what happened.
public struct ActionLogEntry: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        case done, confirmed, cancelled, denied, failed, notUnderstood, paused
    }

    public var date: Date
    public var utterance: String
    public var command: Command?
    public var decision: PolicyDecision?
    public var outcome: Outcome
    public var app: String?
    public var targetLabel: String?
    public var detail: String?

    public init(date: Date = Date(), utterance: String, command: Command?, decision: PolicyDecision?,
                outcome: Outcome, app: String? = nil, targetLabel: String? = nil, detail: String? = nil) {
        self.date = date
        self.utterance = utterance
        self.command = command
        self.decision = decision
        self.outcome = outcome
        self.app = app
        self.targetLabel = targetLabel
        self.detail = detail
    }
}

/// Append-only, local-only log of every action, one JSON object per line.
///
/// It never leaves the Mac. Text typed into password fields is never recorded, because
/// Just Say refuses to type into them in the first place.
public actor ActionLog {
    public let fileURL: URL
    private let encoder: JSONEncoder

    public init(fileURL: URL) {
        self.fileURL = fileURL
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        self.encoder = encoder
    }

    /// `~/Library/Application Support/Just Say/actions.jsonl`
    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Just Say", isDirectory: true).appendingPathComponent("actions.jsonl")
    }

    public func append(_ entry: ActionLogEntry) {
        do {
            var data = try encoder.encode(entry)
            data.append(0x0A)
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: fileURL, options: .atomic)
            }
        } catch {
            // Logging must never break the action itself.
        }
    }

    public func readAll() -> [ActionLogEntry] {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { try? decoder.decode(ActionLogEntry.self, from: Data($0.utf8)) }
    }
}
