import Foundation

/// The study console, as plain values.
public struct StudyState: Equatable, Sendable {
    public struct Step: Equatable, Sendable, Identifiable {
        public var id: Int
        public var condition: String
        public var variant: String
        public var current: Bool
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var time: String
        public var researcher: Bool
        public var kind: String
        public var detail: String
    }

    public static let marks: [(kind: String, label: String)] = [
        ("session-start", "Session start"),
        ("participant-away", "Participant left"),
        ("participant-returned", "Participant returned"),
        ("noticed-update", "Noticed update"),
        ("resumed-task", "Resumed monitoring"),
        ("false-switch", "False switch"),
        ("probe", "Asked “what changed?”"),
        ("session-end", "Session end"),
    ]

    public var plan: [Step]
    public var recent: [Row]
    public var error: String?
    public var susScore: Double?
    public var tlxScore: Double?
    public var presentedPhrase: String
    /// The last text-entry trial, e.g. "32.4 wpm · KSPC 0.84 · 0.0% errors".
    public var lastTrial: String?
    /// The key events since the participant last noticed something: the correct answer
    /// to "what changed?", for scoring.
    public var probeExpected: [String] = []
    /// A probe was asked and not yet scored.
    public var probePending = false
    public var likertDetail: String?

    public static func build(participant: String, condition: String, conditions: [String], variants: [String],
                             entries: [StudyEntry], susAnswers: [Int], tlxRatings: [Int], phraseIndex: Int,
                             lastTrial: TextEntryTrial?, error: String?, session: [StudyEntry] = [], likert: [Int] = [],
                             format: TimeFormatting = TimeFormatting()) -> StudyState {
        let lastProbe = session.last { $0.kind == "probe" || $0.kind == "probe-score" }
        let plan = LatinSquare.plan(participant: participant, conditions: conditions, variants: variants)
        return StudyState(
            plan: plan.enumerated().map { Step(id: $0.offset, condition: $0.element.condition, variant: $0.element.variant,
                                               current: $0.element.condition == condition) },
            recent: entries.prefix(30).map { Row(id: $0.id, time: format.clock($0.at), researcher: $0.source == "researcher",
                                                  kind: $0.kind, detail: $0.detail) },
            error: error,
            susScore: Questionnaires.sus(susAnswers),
            tlxScore: Questionnaires.rawTLX(tlxRatings),
            presentedPhrase: Questionnaires.phrases[phraseIndex % Questionnaires.phrases.count],
            lastTrial: lastTrial.map { t in
                String(format: "%.1f wpm · KSPC %.2f · %.1f%% errors", t.wpm, t.kspc, t.errorRate ?? 0)
            },
            probeExpected: StudyMeasures.probeAnswer(session),
            probePending: lastProbe?.kind == "probe",
            likertDetail: Questionnaires.likert(likert))
    }
}

/// One trial's result, as shown in the console.
public typealias TextEntryTrial = KeystrokeTracker.Summary
