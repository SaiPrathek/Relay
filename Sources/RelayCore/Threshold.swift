import Foundation

/// A price or number the user asked to be told about, taken from the Focus text:
/// "Bitcoin above $44,250", "ACME crossing 185", "NVDA below 120".
///
/// A price ticking is routine, so on a quote page like Google Finance nothing would
/// otherwise reach the user. A threshold they set turns the one crossing that matters
/// into a needs-action change. Relay checks it itself, every read, instead of
/// trusting the model to notice.
public struct Threshold: Equatable, Sendable {
    public enum Direction: String, Sendable { case above, below, crossing }

    public var direction: Direction
    public var value: Double

    public init(direction: Direction, value: Double) {
        self.direction = direction
        self.value = value
    }

    /// Reads the first "above/below/over/under/crossing N" in the focus text.
    public static func parse(_ focus: String) -> Threshold? {
        let words: [(String, Direction)] = [
            ("above", .above), ("over", .above), ("exceeds", .above), (">", .above),
            ("below", .below), ("under", .below), ("<", .below),
            ("crossing", .crossing), ("crosses", .crossing), ("cross", .crossing), ("hits", .crossing), ("reaches", .crossing),
        ]
        let text = focus.lowercased()
        var best: (range: Range<String.Index>, direction: Direction)?
        for (word, direction) in words {
            if let r = text.range(of: word), best.map({ r.lowerBound < $0.range.lowerBound }) ?? true {
                best = (r, direction)
            }
        }
        guard let best, let value = number(in: String(text[best.range.upperBound...])) else { return nil }
        return Threshold(direction: best.direction, value: value)
    }

    /// The first number in a string, ignoring currency signs and thousands separators.
    /// Percentages are not prices, so "-2.38%" gives nil.
    public static func number(in text: String) -> Double? {
        guard let match = text.range(of: #"\d[\d,]*(\.\d+)?\s*%?"#, options: .regularExpression) else { return nil }
        let found = text[match]
        if found.hasSuffix("%") { return nil }
        return Double(found.filter { $0.isNumber || $0 == "." })
    }

    /// Whether moving from `old` to `new` crosses the threshold in its direction.
    public func crossed(from old: Double, to new: Double) -> Bool {
        switch direction {
        case .above: old <= value && new > value
        case .below: old >= value && new < value
        case .crossing: (old - value) * (new - value) < 0 || (old != value && new == value)
        }
    }

    /// A field plausibly holds the watched number when it is within half of the threshold.
    /// This skips changes, volumes and percentages shown next to the price.
    public func plausible(_ number: Double) -> Bool {
        number > value * 0.5 && number < value * 1.5
    }

    /// Checks each numeric field of the new snapshot against its previous value.
    public func check(previous: Snapshot?, current: Snapshot, at date: Date) -> RelayUpdate? {
        guard let previous else { return nil }
        for field in current.fields {
            guard let new = Self.number(in: field.value), plausible(new),
                  let oldText = previous.value(for: field.label), let old = Self.number(in: oldText), plausible(old),
                  crossed(from: old, to: new) else { continue }
            let verb = new > value ? "rose above" : "fell below"
            return RelayUpdate(at: date, title: "\(field.label) \(verb) \(Self.format(value))",
                               detail: "Now \(field.value), was \(oldText). You asked to be told.",
                               importance: .action, field: field.label)
        }
        return nil
    }

    static func format(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

/// Focus also narrows which on-screen lines can interrupt the user. A departures board
/// announces boarding for every flight; with Focus "Flight RA 218" only lines that name
/// RA 218 keep their importance, and the rest become routine (still saved, never alerted).
public enum FocusFilter {
    /// The words of the focus that identify the thing watched: those with digits
    /// ("218", "B12"), else every word of three or more letters.
    public static func keys(_ focus: String) -> [String] {
        let words = focus.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let ids = words.filter { $0.contains(where: \.isNumber) }
        if !ids.isEmpty { return ids }
        let ignore: Set<String> = ["the", "and", "above", "below", "over", "under", "crossing", "flight", "match", "price"]
        return words.filter { $0.count >= 3 && !ignore.contains($0) }
    }

    public static func applies(_ update: RelayUpdate, focus: String) -> RelayUpdate {
        let keys = keys(focus)
        guard !keys.isEmpty, update.importance != .normal else { return update }
        let text = (update.title + " " + update.detail).lowercased()
        let words = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if keys.contains(where: words.contains) { return update }
        // Only a line about something else (another flight, another ticker) is muted:
        // it names an identifier, a code like "b6" or a number of three digits or more.
        // A bare status line ("Boarding") or a log line ("[15:48:10] TEST FAILED") keeps
        // its importance; two-digit parts of clock times do not count.
        let namesOther = words.contains { w in
            let digits = w.filter(\.isNumber).count
            return digits >= 3 || (digits > 0 && w.contains(where: \.isLetter))
        }
        guard namesOther else { return update }
        var routine = update
        routine.importance = .normal
        return routine
    }
}
