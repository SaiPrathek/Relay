import Foundation

/// Post-condition questionnaires.
public enum Questionnaires {
    /// System Usability Scale (Brooke, 1996). Answers 1 (strongly disagree) … 5 (strongly agree).
    public static let susItems = [
        "I think that I would like to use this system frequently.",
        "I found the system unnecessarily complex.",
        "I thought the system was easy to use.",
        "I think that I would need the support of a technical person to be able to use this system.",
        "I found the various functions in this system were well integrated.",
        "I thought there was too much inconsistency in this system.",
        "I would imagine that most people would learn to use this system very quickly.",
        "I found the system very cumbersome to use.",
        "I felt very confident using the system.",
        "I needed to learn a lot of things before I could get going with this system.",
    ]

    /// SUS score 0–100: odd items contribute (answer − 1), even items (5 − answer), sum × 2.5.
    public static func sus(_ answers: [Int]) -> Double? {
        guard answers.count == 10, answers.allSatisfy({ (1...5).contains($0) }) else { return nil }
        let sum = answers.enumerated().map { i, a in i % 2 == 0 ? a - 1 : 5 - a }.reduce(0, +)
        return Double(sum) * 2.5
    }

    /// NASA Task Load Index scales, each rated 0–100 in steps of 5 (low … high; for
    /// performance, perfect … failure).
    public static let tlxScales = [
        ("Mental demand", "How mentally demanding was the task?"),
        ("Physical demand", "How physically demanding was the task?"),
        ("Temporal demand", "How hurried or rushed was the pace of the task?"),
        ("Performance", "How successful were you in accomplishing what you were asked to do?"),
        ("Effort", "How hard did you have to work to accomplish your level of performance?"),
        ("Frustration", "How insecure, discouraged, irritated, stressed and annoyed were you?"),
    ]

    /// Raw TLX: the mean of the six ratings.
    public static func rawTLX(_ ratings: [Int]) -> Double? {
        guard ratings.count == 6, ratings.allSatisfy({ (0...100).contains($0) }) else { return nil }
        return Double(ratings.reduce(0, +)) / 6
    }

    /// Weighted TLX: each scale's weight is how often it was chosen in the 15 pairwise
    /// comparisons (weights sum to 15).
    public static func weightedTLX(_ ratings: [Int], weights: [Int]) -> Double? {
        guard rawTLX(ratings) != nil, weights.count == 6, weights.reduce(0, +) == 15 else { return nil }
        return Double(zip(ratings, weights).map(*).reduce(0, +)) / 15
    }

    /// Relay-specific items after each block, 1 (strongly disagree) … 7 (strongly agree).
    /// The keys are the analysis columns (analysis/analyze.py); the abstract compares
    /// the conditions on trust, control, privacy and convenience.
    public static let likertItems: [(key: String, text: String)] = [
        ("trust", "I trusted Relay to tell me about important changes."),
        ("control", "I felt in control of when the view switched."),
        ("privacy", "I was comfortable with how my screen and camera were used."),
        ("convenience", "Keeping track of the page this way was convenient."),
        ("reliability", "Relay reported the changes that happened reliably."),
    ]

    /// The log detail for complete Likert answers ("trust=6 control=5 …"), or nil.
    public static func likert(_ answers: [Int]) -> String? {
        guard answers.count == likertItems.count, answers.allSatisfy({ (1...7).contains($0) }) else { return nil }
        return zip(likertItems, answers).map { "\($0.key)=\($1)" }.joined(separator: " ")
    }

    /// Phrases for the text-entry task, in the vocabulary of the demo dashboards.
    public static let phrases = [
        "flight RA 218 to Lisbon",
        "gate B18 now boarding",
        "Northside against Riverside",
        "alert when ACME crosses 185",
        "watch the failing refund test",
    ]
}
