import Foundation

/// Comparisons for on-screen text, which arrives with timestamps, ticking counters
/// and the occasional misread character.
public enum TextSimilarity {
    /// Removes a leading clock time such as "[15:46:30] " or "15:46 · ".
    public static func strippingTimestamp(_ line: String) -> String {
        guard let range = line.range(of: #"^\s*\[?\d{1,2}:\d{2}(:\d{2,3})?\]?\s*[·\-–—:]?\s*"#, options: .regularExpression)
        else { return line }
        return String(line[range.upperBound...])
    }

    /// Lowercased letters and digits only.
    public static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// 1 for identical text, 0 for nothing in common (by edit distance).
    public static func similarity(_ a: String, _ b: String) -> Double {
        let n = max(a.count, b.count)
        guard n > 0 else { return 1 }
        return 1 - Double(TextEntryMetrics.msd(a, b)) / Double(n)
    }

    /// Whether two readings are the same line: equal after removing timestamps, or
    /// nearly equal (an OCR misread), ignoring case and punctuation.
    public static func sameLine(_ a: String, _ b: String, threshold: Double = 0.9) -> Bool {
        let x = key(strippingTimestamp(a)), y = key(strippingTimestamp(b))
        return x == y || similarity(x, y) >= threshold
    }

    /// The text with every digit removed, to spot counters that only tick.
    public static func withoutDigits(_ text: String) -> String {
        text.filter { !$0.isNumber }
    }

    /// A change that only moves numbers ("12s • 74 tokens" → "13s • 101 tokens").
    /// On its own this can matter (a gate, a score); it is a tick only when the same
    /// place keeps changing (see ScreenTextLog and SnapshotStore).
    public static func digitsOnlyChange(_ old: String, _ new: String) -> Bool {
        old != new && key(withoutDigits(old)) == key(withoutDigits(new))
    }

    /// A single misread letter in otherwise identical text ("Auto" read as "Autą").
    public static func misread(_ old: String, _ new: String) -> Bool {
        let x = key(old), y = key(new)
        guard x != y, max(x.count, y.count) >= 6, x.filter(\.isNumber) == y.filter(\.isNumber) else { return false }
        return TextEntryMetrics.msd(x, y) <= 1
    }
}
