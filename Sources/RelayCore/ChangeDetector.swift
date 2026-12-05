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
        var changed: [(field: StatusField, old: String?, importance: Importance)] = []
        for field in current.fields {
            let level = importance(label: field.label, value: field.value)
            if let old = before[key(field.label)] {
                if normalize(old.value) != normalize(field.value) { changed.append((field, old.value, level)) }
            } else if level != .normal {
                // An important fact that just appeared, such as a score or an alert.
                changed.append((field, nil, level))
            }
        }
        // Action words that newly appear in the headline, such as "Alert triggered".
        let oldHeadline = previous.headline.lowercased(), newHeadline = current.headline.lowercased()
        if importance(label: "", value: newHeadline) == .action,
           actionWords.contains(where: { newHeadline.contains($0) && !oldHeadline.contains($0) }),
           !changed.contains(where: { $0.importance == .action }) {
            return [RelayUpdate(at: date, title: current.headline,
                                detail: changed.map(describe).joined(separator: " · "), importance: .action)]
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
        // "Alert not triggered" and "no approval needed" are not calls to act.
        let negated = ["not ", "no ", "un"].contains { neg in actionWords.contains { v.contains(neg + $0) } }
        if !negated, actionWords.contains(where: v.contains) { return .action }
        let words = v.split { !$0.isLetter }.map(String.init)
        if words.contains(where: failureWords.contains) { return .action }
        if let first = words.first, finishedWords.contains(first) { return .action }
        if words.contains(where: warningWords.contains) { return .important }
        let l = label.lowercased()
        return importantLabels.contains(where: l.contains) ? .important : .normal
    }

    public static func key(_ label: String) -> String {
        label.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Ignores formatting differences such as "1 - 1" versus "1–1".
    static func normalize(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." }
    }
}
