import AppKit
import RelayCore
import RelayUI
import SwiftUI

/// Console state kept in an object: the Command Line Tools lack SwiftUI's @State macro plugin.
@MainActor
final class StudyForm: ObservableObject {
    @Published var section = 0
    @Published var answer = ""
    /// Unanswered until the participant answers (0 and −1), so nothing is recorded by default.
    @Published var sus = Array(repeating: 0, count: 10)
    @Published var tlx = Array(repeating: -1, count: 6)
    @Published var likert = Array(repeating: 0, count: Questionnaires.likertItems.count)
    @Published var phraseIndex = 0
    @Published private(set) var typed = ""
    @Published var lastTrial: TextEntryTrial?
    private(set) var tracker = KeystrokeTracker()

    func type(_ new: String) {
        tracker.edit(from: typed, to: new, at: Date())
        typed = new
    }

    /// Between blocks and participants: questionnaires start blank again.
    func resetQuestionnaires() {
        sus = Array(repeating: 0, count: 10)
        tlx = Array(repeating: -1, count: 6)
        likert = Array(repeating: 0, count: Questionnaires.likertItems.count)
    }

    func resetTrial() {
        typed = ""
        tracker = KeystrokeTracker()
    }
}

/// Connects the study console to the study log.
struct StudyHost: View {
    @ObservedObject var study: StudyLog
    @StateObject private var form = StudyForm()
    static let variants = ["A", "B", "C"]

    var body: some View {
        StudyScreen(
            state: StudyState.build(participant: study.participant, condition: study.condition, conditions: StudyLog.conditions,
                                    variants: Self.variants, entries: study.recent, susAnswers: form.sus, tlxRatings: form.tlx,
                                    phraseIndex: form.phraseIndex, lastTrial: form.lastTrial, error: study.lastError,
                                    session: study.session, likert: form.likert),
            conditions: StudyLog.conditions,
            bindings: StudyBindings(participant: $study.participant, condition: $study.condition, section: $form.section,
                                    answer: $form.answer, sus: $form.sus, tlx: $form.tlx,
                                    typed: Binding(get: { form.typed }, set: { form.type($0) }), likert: $form.likert),
            actions: StudyActions(
                mark: { study.log($0, source: "researcher") },
                recordAnswer: recordAnswer,
                submitSUS: {
                    if let score = Questionnaires.sus(form.sus) {
                        study.log("sus", "score=\(score) answers=\(form.sus.map(String.init).joined(separator: ","))", source: "researcher")
                        form.sus = Array(repeating: 0, count: 10)
                    }
                },
                submitTLX: {
                    if let score = Questionnaires.rawTLX(form.tlx) {
                        study.log("tlx", "raw=\(score) ratings=\(form.tlx.map(String.init).joined(separator: ","))", source: "researcher")
                        form.tlx = Array(repeating: -1, count: 6)
                    }
                },
                submitPhrase: submitPhrase,
                nextPhrase: {
                    form.phraseIndex += 1
                    form.resetTrial()
                },
                showLog: { NSWorkspace.shared.activateFileViewerSelecting([study.fileURL]) },
                export: { save("relay-study.json") { try study.export(to: $0) } },
                exportMeasures: {
                    save("relay-measures.csv") { url in
                        let entries = StudyEntry.read((try? Data(contentsOf: study.fileURL)) ?? Data())
                        try StudyMeasures.csv(StudyMeasures.rows(entries)).write(to: url, atomically: true, encoding: .utf8)
                    }
                },
                scoreProbe: { study.log("probe-score", $0, source: "researcher") },
                submitLikert: {
                    if let detail = Questionnaires.likert(form.likert) {
                        study.log("likert", detail, source: "researcher")
                        form.likert = Array(repeating: 0, count: Questionnaires.likertItems.count)
                    }
                }))
            // A new participant or block starts with blank questionnaires.
            .onChange(of: study.participant) { form.resetQuestionnaires() }
            .onChange(of: study.condition) { form.resetQuestionnaires() }
    }

    private func recordAnswer() {
        let text = form.answer.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        study.log("answer", text, source: "researcher")
        form.answer = ""
    }

    private func submitPhrase() {
        let presented = Questionnaires.phrases[form.phraseIndex % Questionnaires.phrases.count]
        let summary = form.tracker.summary(final: form.typed, presented: presented)
        form.lastTrial = summary
        if let json = try? JSONEncoder().encode(summary), let detail = String(data: json, encoding: .utf8) {
            study.log("text-entry-trial", detail, source: "researcher")
        }
        form.phraseIndex += 1
        form.resetTrial()
    }

    private func save(_ name: String, _ write: (URL) throws -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try write(url) } catch { NSAlert(error: error).runModal() }
    }
}
