import Foundation

/// Standard text-entry measures (MacKenzie & Soukoreff).
public enum TextEntryMetrics {
    /// Minimum string distance: insertions, deletions and substitutions.
    public static func msd(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// MSD error rate in percent: MSD(P, T) / max(|P|, |T|) × 100.
    public static func errorRate(presented: String, transcribed: String) -> Double {
        let n = max(presented.count, transcribed.count)
        return n == 0 ? 0 : Double(msd(presented, transcribed)) / Double(n) * 100
    }

    /// Words per minute, with a word being five characters. Timing starts at the first
    /// keystroke, so the first character is not counted: (|T| − 1) / s × 60 / 5.
    public static func wpm(transcribed: String, seconds: Double) -> Double {
        guard seconds > 0, transcribed.count > 1 else { return 0 }
        return Double(transcribed.count - 1) / seconds * 60 / 5
    }

    /// Keystrokes per character.
    public static func kspc(keystrokes: Int, transcribed: String) -> Double {
        transcribed.isEmpty ? 0 : Double(keystrokes) / Double(transcribed.count)
    }
}

/// Counts the keystrokes that produced a text field's contents, from its edits.
public struct KeystrokeTracker: Equatable, Sendable {
    public private(set) var keystrokes = 0
    public private(set) var suggestionsAccepted = 0
    public private(set) var firstAt: Date?
    public private(set) var lastAt: Date?

    public init() {}

    /// A change typed by the user: each inserted or deleted character is one keystroke
    /// (a paste counts its length, an upper bound).
    public mutating func edit(from old: String, to new: String, at date: Date) {
        guard old != new else { return }
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let oldRest = old.dropFirst(prefix), newRest = new.dropFirst(prefix)
        let suffix = zip(oldRest.reversed(), newRest.reversed()).prefix { $0 == $1 }.count
        keystrokes += (oldRest.count - suffix) + (newRest.count - suffix)
        stamp(date)
    }

    /// A suggestion accepted with one key or click.
    public mutating func accept(at date: Date) {
        keystrokes += 1
        suggestionsAccepted += 1
        stamp(date)
    }

    private mutating func stamp(_ date: Date) {
        if firstAt == nil { firstAt = date }
        lastAt = date
    }

    public struct Summary: Codable, Equatable, Sendable {
        public var text: String
        public var keystrokes: Int
        public var suggestionsAccepted: Int
        public var seconds: Double
        public var wpm: Double
        public var kspc: Double
        /// Only when a phrase was presented (the text-entry task).
        public var errorRate: Double?

        public init(text: String, keystrokes: Int, suggestionsAccepted: Int, seconds: Double, wpm: Double, kspc: Double,
                    errorRate: Double?) {
            self.text = text
            self.keystrokes = keystrokes
            self.suggestionsAccepted = suggestionsAccepted
            self.seconds = seconds
            self.wpm = wpm
            self.kspc = kspc
            self.errorRate = errorRate
        }
    }

    public func summary(final text: String, presented: String? = nil) -> Summary {
        let seconds = firstAt.flatMap { first in lastAt.map { $0.timeIntervalSince(first) } } ?? 0
        return Summary(text: text, keystrokes: keystrokes, suggestionsAccepted: suggestionsAccepted, seconds: seconds,
                       wpm: TextEntryMetrics.wpm(transcribed: text, seconds: seconds),
                       kspc: TextEntryMetrics.kspc(keystrokes: keystrokes, transcribed: text),
                       errorRate: presented.map { TextEntryMetrics.errorRate(presented: $0, transcribed: text) })
    }
}
