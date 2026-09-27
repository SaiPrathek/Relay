import RelayCore
import SwiftUI

/// Everything the researcher can change in the study console.
public struct StudyBindings {
    public var participant: Binding<String>
    public var condition: Binding<String>
    public var section: Binding<Int>
    public var answer: Binding<String>
    public var sus: Binding<[Int]>
    public var tlx: Binding<[Int]>
    public var typed: Binding<String>
    public var likert: Binding<[Int]>

    public init(participant: Binding<String>, condition: Binding<String>, section: Binding<Int>, answer: Binding<String>,
                sus: Binding<[Int]>, tlx: Binding<[Int]>, typed: Binding<String>, likert: Binding<[Int]> = .constant([0, 0, 0, 0, 0])) {
        self.likert = likert
        self.participant = participant
        self.condition = condition
        self.section = section
        self.answer = answer
        self.sus = sus
        self.tlx = tlx
        self.typed = typed
    }
}

public struct StudyActions {
    public var mark: (String) -> Void
    public var recordAnswer: () -> Void
    public var submitSUS: () -> Void
    public var submitTLX: () -> Void
    public var submitPhrase: () -> Void
    public var nextPhrase: () -> Void
    public var showLog: () -> Void
    public var export: () -> Void
    public var exportMeasures: () -> Void
    public var scoreProbe: (String) -> Void
    public var submitLikert: () -> Void

    public init(mark: @escaping (String) -> Void = { _ in }, recordAnswer: @escaping () -> Void = {},
                submitSUS: @escaping () -> Void = {}, submitTLX: @escaping () -> Void = {},
                submitPhrase: @escaping () -> Void = {}, nextPhrase: @escaping () -> Void = {},
                showLog: @escaping () -> Void = {}, export: @escaping () -> Void = {}, exportMeasures: @escaping () -> Void = {},
                scoreProbe: @escaping (String) -> Void = { _ in }, submitLikert: @escaping () -> Void = {}) {
        self.scoreProbe = scoreProbe
        self.submitLikert = submitLikert
        self.mark = mark
        self.recordAnswer = recordAnswer
        self.submitSUS = submitSUS
        self.submitTLX = submitTLX
        self.submitPhrase = submitPhrase
        self.nextPhrase = nextPhrase
        self.showLog = showLog
        self.export = export
        self.exportMeasures = exportMeasures
    }
}

/// The researcher's console: setup and counterbalancing, timed marks, the
/// text-entry task, questionnaires and the log.
public struct StudyScreen: View {
    let state: StudyState
    let conditions: [String]
    let b: StudyBindings
    let actions: StudyActions

    public init(state: StudyState, conditions: [String], bindings: StudyBindings, actions: StudyActions) {
        self.state = state
        self.conditions = conditions
        self.b = bindings
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: b.section) {
                Text("Session").tag(0)
                Text("Text entry").tag(1)
                Text("SUS").tag(2)
                Text("NASA-TLX").tag(3)
                Text("Ratings").tag(4)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch b.section.wrappedValue {
            case 1: textEntry
            case 2: sus
            case 3: tlx
            case 4: ratings
            default: session
            }
            if let error = state.error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            HStack {
                Text("● researcher   ○ Relay (automatic)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show Log File", action: actions.showLog)
                Button("Export Measures CSV…", action: actions.exportMeasures)
                Button("Export JSON…", action: actions.export)
            }
        }
        .padding(20)
        .frame(width: 660)
    }

    private var session: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                TextField("Participant code", text: b.participant).frame(width: 140)
                Picker("Condition", selection: b.condition) {
                    ForEach(conditions, id: \.self) { Text($0) }
                }
                .frame(width: 200)
                Spacer()
            }
            GroupBox("Order for this participant (balanced Latin square)") {
                HStack(spacing: 8) {
                    ForEach(state.plan) { step in
                        HStack(spacing: 6) {
                            Text("\(step.id + 1)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                            Text(step.condition).fontWeight(step.current ? .semibold : .regular)
                            Text("scenario \(step.variant)").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(step.current ? Color.accentColor.opacity(0.18) : Theme.groupFill))
                        if step.id < state.plan.count - 1 { Image(systemName: "arrow.right").foregroundStyle(.tertiary) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(4)
            }
            Text("Press a mark the moment it happens: ⌃⌥1–⌃⌥8 work from any app, so the participant's window keeps focus. Use participant codes, never names.")
                .font(.callout).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], spacing: 8) {
                ForEach(Array(StudyState.marks.enumerated()), id: \.offset) { i, mark in
                    Button { actions.mark(mark.kind) } label: {
                        HStack {
                            Text(mark.label)
                            Spacer()
                            Text("⌃⌥\(i + 1)").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
            if state.probePending { probe }
            HStack {
                TextField("Participant answer or observation", text: b.answer).onSubmit(actions.recordAnswer)
                Button("Record", action: actions.recordAnswer)
            }
            log
        }
    }

    private var log: some View {
        GroupBox("Recent entries") {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(state.recent) { row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.time).monospacedDigit().foregroundStyle(.secondary)
                            Text(row.researcher ? "●" : "○").foregroundStyle(row.researcher ? Color.accentColor : .secondary)
                            Text(row.kind).fontWeight(.medium)
                            Text(row.detail).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .scaledFont(11)
                    }
                    if state.recent.isEmpty { Text("Nothing recorded yet.").font(.callout).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 150)
        }
    }

    /// The correct answer to "what changed?" and three scoring buttons.
    private var probe: some View {
        GroupBox("Score the answer to “what changed?”") {
            VStack(alignment: .leading, spacing: 8) {
                if state.probeExpected.isEmpty {
                    Text("Nothing changed since they last noticed something: “nothing” is correct.").foregroundStyle(.secondary)
                } else {
                    Text("Changed since they last noticed:").font(.callout).foregroundStyle(.secondary)
                    ForEach(state.probeExpected, id: \.self) { Text("• \($0)").fontWeight(.medium) }
                }
                HStack {
                    Button("Correct") { actions.scoreProbe("correct") }
                    Button("Partly") { actions.scoreProbe("partial") }
                    Button("Wrong") { actions.scoreProbe("wrong") }
                }
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private var ratings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("After each block: 1 = strongly disagree, 7 = strongly agree.").font(.callout).foregroundStyle(.secondary)
            ForEach(Array(Questionnaires.likertItems.enumerated()), id: \.offset) { i, item in
                HStack {
                    Text(item.text).scaledFont(12).frame(maxWidth: .infinity, alignment: .leading)
                    Picker("", selection: Binding(get: { b.likert.wrappedValue[i] }, set: { b.likert.wrappedValue[i] = $0 })) {
                        ForEach(1...7, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                    .accessibilityLabel(item.key)
                }
            }
            HStack {
                Text(state.likertDetail == nil ? "Answer all five items" : "Ready to record").fontWeight(.semibold)
                Spacer()
                Button("Record Ratings", action: actions.submitLikert).disabled(state.likertDetail == nil)
            }
        }
    }

    private var textEntry: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The participant types the phrase below as quickly and accurately as they can, then presses Return. Relay records words per minute, keystrokes per character and the error rate (minimum string distance).")
                .font(.callout).foregroundStyle(.secondary)
            Text(state.presentedPhrase)
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.groupFill))
            TextField("Type the phrase", text: b.typed)
                .font(.system(size: 18, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .onSubmit(actions.submitPhrase)
            HStack {
                if let trial = state.lastTrial { Label(trial, systemImage: "gauge.with.dots.needle.33percent").monospacedDigit() }
                Spacer()
                Button("Next Phrase", action: actions.nextPhrase)
                Button("Submit", action: actions.submitPhrase).buttonStyle(PrimaryButtonStyle(height: 30))
            }
        }
    }

    private var sus: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("System Usability Scale: 1 = strongly disagree, 5 = strongly agree.").font(.callout).foregroundStyle(.secondary)
            ForEach(Array(Questionnaires.susItems.enumerated()), id: \.offset) { i, item in
                HStack {
                    Text("\(i + 1). \(item)").scaledFont(12).frame(maxWidth: .infinity, alignment: .leading)
                    Picker("", selection: Binding(get: { b.sus.wrappedValue[i] }, set: { b.sus.wrappedValue[i] = $0 })) {
                        ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 170)
                    .accessibilityLabel("Item \(i + 1)")
                }
            }
            HStack {
                Text(state.susScore.map { String(format: "SUS score %.1f / 100", $0) } ?? "Answer all ten items").fontWeight(.semibold)
                Spacer()
                Button("Record SUS", action: actions.submitSUS).disabled(state.susScore == nil)
            }
        }
    }

    private var tlx: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NASA Task Load Index: rate each from very low (0) to very high (100); for performance, from perfect (0) to failure (100).")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(Array(Questionnaires.tlxScales.enumerated()), id: \.offset) { i, scale in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(scale.0).fontWeight(.medium)
                        Text(scale.1).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(b.tlx.wrappedValue[i] < 0 ? "—" : "\(b.tlx.wrappedValue[i])").monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(max(0, b.tlx.wrappedValue[i])) }, set: { b.tlx.wrappedValue[i] = Int($0) }),
                           in: 0...100, step: 5)
                        .accessibilityLabel(scale.0)
                }
            }
            HStack {
                Text(state.tlxScore.map { String(format: "Raw TLX %.1f", $0) } ?? "Rate all six scales").fontWeight(.semibold)
                Spacer()
                Button("Record TLX", action: actions.submitTLX).disabled(state.tlxScore == nil)
            }
        }
    }
}
