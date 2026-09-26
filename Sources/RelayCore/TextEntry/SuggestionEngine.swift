import Foundation

/// Word and phrase prediction for the Focus field, from the text on screen.
///
/// The vocabulary is what the watched window shows right now (ScreenTextLog), so
/// "RA" suggests "RA 218" on a flights board. Suggestions are whole replacements for
/// the field. At most three are offered, keeping the choice cheap (Hick–Hyman).
public struct SuggestionEngine: Sendable {
    struct Gram: Hashable {
        var words: [String]
        var before: String?
    }

    private var grams: [Gram: Int] = [:]
    private var weight: [Gram: Int] = [:]
    static let stopwords: Set<String> = ["the", "and", "for", "with", "from", "that", "this", "are", "was", "you", "your", "all", "not"]

    public init(lines: [String]) {
        for line in lines {
            let words = Self.words(line)
            let lineWeight = ChangeDetector.importance(label: "", value: line).rank
            for i in words.indices {
                for n in 1...4 where i + n <= words.count {
                    let gram = Gram(words: Array(words[i..<(i + n)]), before: i > 0 ? words[i - 1].lowercased() : nil)
                    grams[gram, default: 0] += 1
                    weight[gram] = max(weight[gram] ?? 0, lineWeight)
                }
            }
        }
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || ",;|·•()[]{}\"".contains($0) })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".:!?")) }
            .filter { !$0.isEmpty }
    }

    public func suggest(for text: String, limit: Int = 3) -> [String] {
        let endsWithSpace = text.last?.isWhitespace ?? false
        var typed = Self.words(text)
        let partial = endsWithSpace ? "" : (typed.popLast() ?? "")
        let previous = typed.last?.lowercased()
        let context = typed.joined(separator: " ")
        guard !partial.isEmpty || previous != nil else { return [] }

        var scored: [(text: String, score: Double)] = []
        for (gram, count) in grams {
            let first = gram.words[0]
            if !partial.isEmpty {
                guard first.lowercased().hasPrefix(partial.lowercased()), gram.words.joined(separator: " ").count > partial.count
                else { continue }
            } else {
                guard gram.before == previous, gram.words.count <= 2 else { continue }
            }
            let joined = gram.words.joined(separator: " ")
            if gram.words.count == 1, first.count < 3, !first.contains(where: \.isNumber) { continue }
            if Self.stopwords.contains(first.lowercased()) || Self.stopwords.contains(gram.words.last!.lowercased()) { continue }
            // Short identifiers like "RA 218" are what people focus on; long phrases rarely are.
            let identifier = gram.words.count <= 2 && joined.contains(where: \.isNumber)
            var score = Double(count) + (identifier ? 3 : 0) + Double(weight[gram] ?? 0) * 0.5
            score -= Double(max(0, gram.words.count - (identifier ? 2 : 1))) * 1.5
            if !partial.isEmpty && first.lowercased() == partial.lowercased() && gram.words.count == 1 { continue }
            scored.append(((context.isEmpty ? "" : context + " ") + joined, score))
        }
        var seen = Set<String>()
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.text < $1.text }
            .map(\.text)
            .filter { seen.insert($0.lowercased()).inserted }
            .prefix(limit)
            .map { $0 }
    }
}
