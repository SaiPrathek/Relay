import AppKit
import SwiftUI

/// Researcher controls. Marks made here are the ground truth that Relay's own
/// automatic log is compared against.
final class AnswerForm: ObservableObject {
    @Published var text = ""
}

struct StudyView: View {
    @ObservedObject var study: StudyLog
    @StateObject private var answer = AnswerForm()

    private let marks: [(String, String)] = [
        ("session-start", "Session start"),
        ("participant-away", "Participant left"),
        ("participant-returned", "Participant returned"),
        ("noticed-update", "Noticed update"),
        ("resumed-task", "Resumed monitoring"),
        ("false-switch", "False switch"),
        ("session-end", "Session end"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Use participant codes, not names. Press “Participant left” and “Participant returned” when they physically move, before Relay reacts.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                TextField("Participant code", text: $study.participant).frame(width: 160)
                Picker("Condition", selection: $study.condition) {
                    ForEach(StudyLog.conditions, id: \.self) { Text($0) }
                }
                .frame(width: 220)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 8) {
                ForEach(marks, id: \.0) { kind, label in
                    Button(label) { study.log(kind, source: "researcher") }
                        .frame(maxWidth: .infinity)
                }
            }
            HStack {
                TextField("Participant answer or observation", text: $answer.text)
                    .onSubmit(recordAnswer)
                Button("Record Answer", action: recordAnswer)
                    .disabled(answer.text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            GroupBox("Recent entries") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(study.recent) { entry in
                            HStack(alignment: .firstTextBaseline) {
                                Text(entry.at.formatted(date: .omitted, time: .standard)).monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Text(entry.source == "researcher" ? "●" : "○")
                                    .foregroundStyle(entry.source == "researcher" ? .blue : .secondary)
                                Text(entry.kind).fontWeight(.medium)
                                Text(entry.detail).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .font(.system(size: 11))
                        }
                        if study.recent.isEmpty {
                            Text("Nothing recorded yet.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 170)
            }
            if let error = study.lastError {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Text("● researcher  ○ Relay (automatic)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show Log File") { NSWorkspace.shared.activateFileViewerSelecting([study.fileURL]) }
                Button("Export JSON…", action: export)
            }
        }
        .padding(20)
        .frame(width: 640)
    }

    private func recordAnswer() {
        let text = answer.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        study.log("answer", text, source: "researcher")
        answer.text = ""
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "relay-study.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try study.export(to: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
