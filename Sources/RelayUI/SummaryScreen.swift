import RelayCore
import SwiftUI

/// Shown when recording stops, so Stop has a visible result.
public struct SummaryScreen<ExportMenu: View>: View {
    let state: SummaryState
    let exportMenu: ExportMenu
    let onBookmark: (UUID) -> Void
    let openHistory: () -> Void
    let done: () -> Void
    /// "Quit" when the summary was shown because Relay is quitting.
    let doneLabel: String

    public init(state: SummaryState, onBookmark: @escaping (UUID) -> Void, openHistory: @escaping () -> Void,
                done: @escaping () -> Void, doneLabel: String = "Done", @ViewBuilder exportMenu: () -> ExportMenu) {
        self.doneLabel = doneLabel
        self.state = state
        self.onBookmark = onBookmark
        self.openHistory = openHistory
        self.done = done
        self.exportMenu = exportMenu()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").scaledFont(26).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Session saved").font(.title2.weight(.semibold))
                    Text("\(state.window) · \(state.app)").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack(spacing: 10) {
                stat(state.duration, "recorded", symbol: "clock")
                stat("\(state.changes)", state.changes == 1 ? "change" : "changes", symbol: "list.bullet")
                stat("\(state.needsAction)", "need action", symbol: ImportanceStyle(.action).symbol, tint: .red)
                stat("\(state.important)", "important", symbol: ImportanceStyle(.important).symbol, tint: .orange)
                stat("\(state.saved)", "saved", symbol: "star")
            }
            if state.highlights.isEmpty {
                Text("No important changes were detected.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(state.highlights) { ChangeRow($0, titleSize: 13, onBookmark: onBookmark) }
                }
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.groupFill))
            }
            Text("Every change and snapshot is in History, where you can look back or export it later.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                exportMenu
                Button("Open in History", action: openHistory)
                Spacer()
                Button(doneLabel, action: done).buttonStyle(PrimaryButtonStyle(height: 30)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    private func stat(_ value: String, _ label: String, symbol: String, tint: Color = .secondary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.groupFill))
        .accessibilityElement(children: .combine)
    }
}
