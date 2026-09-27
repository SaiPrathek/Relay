import Foundation

/// Turns two consecutive readings into updates.
///
/// Small local models read a screen well but are unreliable at describing what
/// changed, so Relay compares the key facts itself. When the model does describe
/// changes (Claude does), those are used instead.
public enum ChangeDetector {
    /// Values that ask the person to do something now.
    static let actionWords = ["boarding", "final call", "gate closing", "triggered", "approval", "action required", "now boarding",
                              "task complete", "waiting for your", "needs your"]
    /// Whole words that mean something went wrong; "0 errors" does not match.
    static let failureWords: Set<String> = ["failed", "failure", "fail", "error", "fatal", "crashed", "exception", "cancelled", "canceled"]
    /// A value that starts with one of these means the job has finished ("DONE - waiting…");
    /// "Phase 2/5 done" does not match.
    static let finishedWords: Set<String> = ["done", "complete", "completed", "finished", "succeeded"]
    /// Whole words that are worth knowing about soon whatever the field is called.
    static let warningWords: Set<String> = ["warning", "warnings", "deprecated", "retrying"]
    /// Phrases that mark a milestone in whatever is followed (a match, a flight, a
    /// market), also worth knowing about soon. From the dashboard runs: "Half time" and
    /// "Full time" replaced a ticking minute and were rated routine (I-30).
    static let milestonePhrases = ["half time", "half-time", "halftime", "full time", "full-time", "fulltime", "final score",
                                   "delayed", "departed", "gate change", "red card", "suspended", "halted", "market closed"]
    /// Facts whose change is worth knowing about soon.
    /// Most telling first; also used to order several changes found together.
    static let importantLabels = ["alert", "score", "gate", "status", "delay", "departure", "estimated", "result", "phase", "state"]

    public static func updates(previous: Snapshot?, current: Snapshot,
                               described: [ScreenObservation.Change], at date: Date) -> [RelayUpdate] {
        if !described.isEmpty {
            return described.map { RelayUpdate(at: date, title: $0.title, detail: $0.detail, importance: $0.importance) }
        }
        guard let previous else {
            return [RelayUpdate(at: date, title: current.headline, detail: "Relay started reading this window.")]
        }
        let before = Dictionary(previous.fields.map { (key($0.label), $0) }, uniquingKeysWith: { a, _ in a })
        let nowKeys = Set(current.fields.map { key($0.label) })
        // A field the model renamed ("Status" → "State") keeps its value: not a change.
        let orphans = previous.fields.filter { !nowKeys.contains(key($0.label)) }
        var renamed = Set<String>()
        var changed: [(field: StatusField, old: String?, importance: Importance)] = []
        for field in current.fields {
            let level = importance(label: field.label, value: field.value)
            if let old = before[key(field.label)] {
                guard normalize(old.value) != normalize(field.value) else { continue }
                // A value the previous reading also had under this label is not new.
                if previous.fields.contains(where: { key($0.label) == key(field.label) && normalize($0.value) == normalize(field.value) }) { continue }
                changed.append((field, old.value, level))
            } else if let twin = orphans.first(where: { normalize($0.value) == normalize(field.value) }) {
                renamed.insert(key(twin.label))
            } else if level != .normal {
                // An important fact that just appeared, such as a score or an alert.
                changed.append((field, nil, level))
            }
        }
        // An important fact that disappeared, such as an alert that cleared.
        for gone in orphans where !renamed.contains(key(gone.label)) {
            let level = importance(label: gone.label, value: "")
            if level != .normal { changed.append((StatusField(label: gone.label, value: "cleared"), gone.value, level)) }
        }
        // Action words that newly appear in the headline, such as "Alert triggered"
        // (after "not triggered", which says the opposite).
        let oldHeadline = previous.headline.lowercased(), newHeadline = current.headline.lowercased()
        if actionWords.contains(where: { affirms(newHeadline, $0) && !affirms(oldHeadline, $0) }),
           !changed.contains(where: { $0.importance == .action }) {
            return [RelayUpdate(at: date, title: current.headline,
                                detail: changed.map(describe).joined(separator: " · "), importance: .action)]
        }
        // The headline is the followed item's status. When it changes but no field does
        // (the gate or status lived only in the headline), that is still a change.
        if changed.isEmpty, normalize(previous.headline) != normalize(current.headline), !current.headline.isEmpty {
            let level: Importance = importance(label: "status", value: current.headline) == .action ? .action : .important
            return [RelayUpdate(at: date, title: current.headline, detail: "Was: \(previous.headline)", importance: level)]
        }
        guard !changed.isEmpty else { return [] }
        let rank: [Importance: Int] = [.normal: 0, .important: 1, .action: 2]
        let labelRank = { (label: String) in
            importantLabels.firstIndex { label.lowercased().contains($0) } ?? importantLabels.count
        }
        changed.sort {
            rank[$0.importance]! != rank[$1.importance]!
                ? rank[$0.importance]! > rank[$1.importance]!
                : labelRank($0.field.label) < labelRank($1.field.label)
        }
        let lead = changed[0]
        let title = lead.old.map { "\(lead.field.label): \($0) → \(lead.field.value)" }
            ?? "\(lead.field.label): \(lead.field.value)"
        return [RelayUpdate(
            at: date,
            title: title,
            detail: changed.dropFirst().map(describe).joined(separator: " · "),
            importance: lead.importance,
            field: lead.field.label
        )]
    }

    static func describe(_ change: (field: StatusField, old: String?, importance: Importance)) -> String {
        change.old.map { "\(change.field.label) \($0) → \(change.field.value)" } ?? "\(change.field.label) \(change.field.value)"
    }

    static func importance(label: String, value: String) -> Importance {
        let v = value.lowercased()
        if actionWords.contains(where: { affirms(v, $0) }) { return .action }
        // "0 failed", "0 errors" and "failed: 0" report that nothing went wrong.
        let cleaned = v.replacingOccurrences(of: #"\b0\s+(failed|failures?|errors?|warnings?)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\b(failed|failures?|errors?|warnings?)\s*:\s*0\b"#, with: " ", options: .regularExpression)
        let words = cleaned.split { !$0.isLetter }.map(String.init)
        if words.contains(where: failureWords.contains) { return .action }
        if finished(TextSimilarity.strippingTimestamp(cleaned)) { return .action }
        if words.contains(where: warningWords.contains) { return .important }
        if milestonePhrases.contains(where: { affirms(cleaned, $0) }) { return .important }
        let l = label.lowercased()
        return importantLabels.contains(where: l.contains) ? .important : .normal
    }

    /// A value that reports that a job finished: "Done", "DONE - waiting…",
    /// "Completed successfully", "Finished in 3 s"; not "Complete the form".
    static func finished(_ value: String) -> Bool {
        let tokens = value.split(separator: " ").map(String.init)
        guard let first = tokens.first.map({ $0.lowercased().filter(\.isLetter) }), finishedWords.contains(first) else { return false }
        guard tokens.count > 1 else { return true }
        let next = tokens[1].lowercased()
        return ["-", "–", "—", ":", "·", "in", "successfully", "with", "at", "after", "ok", "(", "✓"].contains { next.hasPrefix($0) }
            || tokens[0].hasSuffix(":") || tokens[0].hasSuffix(".") || tokens[0].hasSuffix("!")
    }

    /// Importance of a line of text that appeared on screen. Urgent words count only
    /// when the line reads like a status ("ERROR: …", "Build failed", "3 tests failed",
    /// "Done in 2 s"), not when a sentence merely mentions an error.
    public static func lineImportance(_ line: String) -> Importance {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let body = TextSimilarity.strippingTimestamp(trimmed)
        let level = importance(label: "", value: body)
        guard level != .normal else { return .normal }
        // A status keyword that opens the line and is followed by ":", "]", "!" or a dash.
        if body.range(of: #"^\W{0,3}(error|errors|fatal|fail|failed|failure|warning|warn|done|complete|completed|finished|succeeded|task complete)\b\s*[:\]!\-–—]"#,
                      options: [.regularExpression, .caseInsensitive]) != nil { return level }
        // A timestamped log line is a status by nature.
        if body != trimmed { return level }
        let words = body.split(whereSeparator: \.isWhitespace).map { String($0) }
        guard words.count <= 8 else { return .normal }
        // In a short line the urgent word must be emphasised (capitals) or end the
        // clause: "Build failed", "All jobs have failed", "Failed in 52 seconds".
        let urgent = failureWords.union(warningWords).union(finishedWords)
        for (i, word) in words.enumerated() {
            let bare = word.lowercased().filter(\.isLetter)
            guard urgent.contains(bare) else { continue }
            let capitals = word.filter(\.isLetter).allSatisfy(\.isUppercase) && word.filter(\.isLetter).count > 2
            let endsClause = i == words.count - 1 || word.last.map { "!:)".contains($0) } == true
            let opens = i == 0 && word.first?.isUppercase == true
            if capitals || endsClause || opens { return level }
        }
        return actionWords.contains(where: { containsPhrase(body.lowercased(), $0) }) ? level : .normal
    }

    /// The phrase appears and is not negated ("not triggered", "no approval needed").
    static func affirms(_ text: String, _ phrase: String) -> Bool {
        guard containsPhrase(text, phrase) else { return false }
        return !["not ", "no ", "un", "non-", "never "].contains { containsPhrase(text, $0.trimmingCharacters(in: .whitespaces) + " " + phrase) || text.contains($0 + phrase) }
    }

    /// Whole-word (or whole-phrase) match, so "approval" does not match "disapproval".
    static func containsPhrase(_ text: String, _ phrase: String) -> Bool {
        text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: phrase) + "\\b", options: .regularExpression) != nil
    }

    public static func key(_ label: String) -> String {
        label.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Ignores formatting differences such as "1 - 1" versus "1–1".
    /// Also ignores a leading timestamp and trailing dots or an ellipsis.
    static func normalize(_ value: String) -> String {
        var v = TextSimilarity.strippingTimestamp(value).lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." }
        while v.hasSuffix(".") { v.removeLast() }
        return v
    }
}
