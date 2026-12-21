import CoreGraphics
import Foundation

/// A plain-data description of one on-screen element, numbered for the overlay.
///
/// Platform code (the macOS Accessibility layer today) produces these; everything in
/// `JustSayCore` reasons about them without touching live UI objects, so it stays testable.
public struct UIElementInfo: Equatable, Sendable, Codable, Identifiable {
    /// The number shown on screen, starting at 1 in reading order.
    public var id: Int
    /// The platform role, e.g. "AXButton".
    public var role: String
    public var subrole: String?
    /// The best human-readable label we could find.
    public var label: String
    /// Global screen coordinates, origin at the top-left of the primary display.
    public var frame: CGRect
    public var isEnabled: Bool
    /// True for password fields. Just Say never types into or reads these.
    public var isSecure: Bool

    public init(id: Int, role: String, subrole: String? = nil, label: String, frame: CGRect,
                isEnabled: Bool = true, isSecure: Bool = false) {
        self.id = id
        self.role = role
        self.subrole = subrole
        self.label = label
        self.frame = frame
        self.isEnabled = isEnabled
        self.isSecure = isSecure
    }

    /// A role name for people: "AXPopUpButton" → "pop up button".
    public var friendlyRole: String {
        let name = role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
        var words: [String] = []
        var current = ""
        for character in name {
            if character.isUppercase, !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        return words.joined(separator: " ").lowercased()
    }
}

/// The result of resolving a spoken label against what is on screen.
public enum MatchResult: Equatable, Sendable {
    case match(UIElementInfo)
    /// Several elements fit about equally well; ask the user to pick a number.
    case ambiguous([UIElementInfo])
    case none
}

public enum ElementMatcher {
    /// Below this score, a label is not considered a match at all.
    public static let threshold = 0.6
    /// Candidates within this score of the best are treated as ties.
    public static let tieMargin = 0.05

    public static func resolve(_ target: ElementTarget, in elements: [UIElementInfo]) -> MatchResult {
        switch target {
        case .number(let number):
            if let element = elements.first(where: { $0.id == number }) { return .match(element) }
            return .none
        case .label(let label):
            return match(label: label, in: elements)
        }
    }

    public static func match(label: String, in elements: [UIElementInfo]) -> MatchResult {
        let query = Text.normalize(label)
        guard !query.isEmpty else { return .none }

        var scored: [(element: UIElementInfo, score: Double)] = []
        for element in elements where element.isEnabled {
            let score = Text.similarity(query: query, label: Text.normalize(element.label))
            if score >= threshold { scored.append((element, score)) }
        }
        scored.sort { $0.score > $1.score }

        guard let best = scored.first else { return .none }
        let ties = scored.filter { best.score - $0.score <= tieMargin }
        if ties.count == 1 { return .match(best.element) }

        // Identical labels on identical roles: prefer the first in reading order only if
        // they are literally the same control drawn twice (same frame). Otherwise ask.
        let frames = Set(ties.map { "\($0.element.frame)" })
        if frames.count == 1 { return .match(best.element) }
        return .ambiguous(ties.map(\.element))
    }

    /// Best fuzzy match of a spoken app name among installed or running app names.
    public static func bestName(for query: String, among names: [String]) -> String? {
        let normalizedQuery = Text.normalize(query)
        guard !normalizedQuery.isEmpty else { return nil }
        var best: (name: String, score: Double)?
        for name in names {
            let score = Text.similarity(query: normalizedQuery, label: Text.normalize(name))
            guard score >= threshold else { continue }
            // Prefer higher scores, then shorter names ("Mail" over "Mailplane" for "mail").
            if let current = best {
                if score > current.score || (score == current.score && name.count < current.name.count) {
                    best = (name, score)
                }
            } else {
                best = (name, score)
            }
        }
        return best?.name
    }
}
