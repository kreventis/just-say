import Foundation

/// Small, dependency-free text helpers shared by the grammar and the matchers.
public enum Text {
    /// Lowercases, folds accents, turns punctuation into spaces and collapses whitespace.
    /// "Send…  Now!" → "send now"
    public static func normalize(_ string: String) -> String {
        let folded = string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var scalars = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                scalars.append(scalar)
            } else {
                scalars.append(" ")
            }
        }
        return String(scalars).split(separator: " ").joined(separator: " ")
    }

    /// Words of a normalized string.
    public static func words(_ string: String) -> [String] {
        normalize(string).split(separator: " ").map(String.init)
    }

    /// A deliberately small English stemmer for matching spoken words to labels. Both sides
    /// are stemmed, so stems only need to agree, not be real words:
    /// "replied"/"reply" → "reply", "archives"/"archive" → "archiv", "saved"/"save" → "sav".
    public static func stem(_ word: String) -> String {
        func drop(_ suffix: String, adding replacement: String = "") -> String? {
            guard word.hasSuffix(suffix), word.count - suffix.count >= 3 else { return nil }
            return String(word.dropLast(suffix.count)) + replacement
        }
        let base = drop("ied", adding: "y") ?? drop("ies", adding: "y")
            ?? drop("ing") ?? drop("ed") ?? (word.hasSuffix("ss") ? nil : drop("s")) ?? word
        return base.count > 3 && base.hasSuffix("e") ? String(base.dropLast()) : base
    }

    /// Levenshtein edit distance between two strings, by Unicode character.
    public static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs), b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// 0…1 similarity of two already-normalized strings, tolerant of speech-to-text slips.
    ///
    /// - 1.0: identical
    /// - 0.9: the query is a whole-word prefix of the label ("send" vs "send now")
    /// - 0.8: every query word appears in the label
    /// - otherwise: the better of word overlap and character edit similarity
    public static func similarity(query: String, label: String) -> Double {
        guard !query.isEmpty, !label.isEmpty else { return 0 }
        if query == label { return 1 }
        let queryWords = query.split(separator: " ").map(String.init)
        let labelWords = label.split(separator: " ").map(String.init)
        if labelWords.starts(with: queryWords) { return 0.9 }
        let labelSet = Set(labelWords)
        if queryWords.allSatisfy(labelSet.contains) { return 0.8 }
        // Recognizers often get the word right and the ending wrong: "replied" for "Reply".
        let queryStems = queryWords.map(stem), labelStems = labelWords.map(stem)
        if queryStems == labelStems { return 0.85 }
        if labelStems.starts(with: queryStems) { return 0.75 }

        let querySet = Set(queryWords)
        let overlap = Double(querySet.intersection(labelSet).count) / Double(querySet.union(labelSet).count)
        let longest = max(query.count, label.count)
        let edit = 1 - Double(editDistance(query, label)) / Double(longest)
        return max(overlap * 0.8, edit * 0.85)
    }
}

/// Parses spoken numbers, because speech-to-text writes "twelve" as often as "12".
public enum NumberWords {
    private static let units: [String: Int] = [
        "zero": 0, "oh": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11,
        "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    /// Words speech-to-text commonly produces for a lone number after "click".
    private static let soundalikes: [String: Int] = [
        "won": 1, "to": 2, "too": 2, "tree": 3, "for": 4, "fore": 4, "ate": 8,
    ]

    /// Parses "12", "twelve", "twenty one", "one hundred and five". Returns nil for anything else.
    /// - Parameter allowSoundalikes: accept "to"/"for"/"ate" as 2/4/8 when the whole phrase is that word.
    public static func parse(_ words: [String], allowSoundalikes: Bool = false) -> Int? {
        guard !words.isEmpty else { return nil }
        if words.count == 1 {
            if let number = Int(words[0]), number >= 0 { return number }
            if allowSoundalikes, let number = soundalikes[words[0]] { return number }
        }
        var total = 0
        var current = 0
        var sawNumber = false
        for word in words {
            if word == "and" && sawNumber { continue }
            if let value = units[word] {
                current += value
            } else if let value = tens[word] {
                current += value
            } else if word == "hundred", sawNumber || current > 0 {
                current = max(current, 1) * 100
            } else if word == "thousand", sawNumber || current > 0 {
                total += max(current, 1) * 1000
                current = 0
            } else if let value = Int(word), value >= 0 {
                current += value
            } else {
                return nil
            }
            sawNumber = true
        }
        return sawNumber ? total + current : nil
    }
}
