import AppKit
import RelayCore
import RelayUI
import SwiftUI

/// Console state kept in an object: the Command Line Tools lack SwiftUI's @State macro plugin.
@MainActor
final class StudyForm: ObservableObject {
    @Published var section = 0
    @Published var answer = ""
    @Published var sus = Array(repeating: 3, count: 10)
    @Published var tlx = Array(repeating: 50, count: 6)
    @Published var phraseIndex = 0
    @Published private(set) var typed = ""
    @Published var lastTrial: TextEntryTrial?
    private(set) var tracker = KeystrokeTracker()

    func type(_ new: String) {
        tracker.edit(from: typed, to: new, at: Date())
        typed = new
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
                                    phraseIndex: form.phraseIndex, lastTrial: form.lastTrial, error: study.lastError),
            conditions: StudyLog.conditions,
            bindings: StudyBindings(participant: $study.participant, condition: $study.condition, section: $form.section,
                                    answer: $form.answer, sus: $form.sus, tlx: $form.tlx,
                                    typed: Binding(get: { form.typed }, set: { form.type($0) })),
            actions: StudyActions(
                mark: { study.log($0, source: "researcher") },
                recordAnswer: recordAnswer,
                submitSUS: {
                    if let score = Questionnaires.sus(form.sus) {
                        study.log("sus", "score=\(score) answers=\(form.sus.map(String.init).joined(separator: ","))", source: "researcher")
                    }
                },
                submitTLX: {
                    if let score = Questionnaires.rawTLX(form.tlx) {
                        study.log("tlx", "raw=\(score) ratings=\(form.tlx.map(String.init).joined(separator: ","))", source: "researcher")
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
                }))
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
