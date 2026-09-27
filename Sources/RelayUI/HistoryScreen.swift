import RelayCore
import SwiftUI

/// What the History window asks its host to do.
public struct HistoryActions {
    public var bookmark: (UUID, String) -> Void
    public var export: (String, String) -> Void
    public var reveal: (String) -> Void

    public init(bookmark: @escaping (UUID, String) -> Void = { _, _ in }, export: @escaping (String, String) -> Void = { _, _ in },
                reveal: @escaping (String) -> Void = { _ in }) {
        self.bookmark = bookmark
        self.export = export
        self.reveal = reveal
    }
}

/// Past sessions and saved changes. Rows are the same `ChangeRow` as the large view,
/// the recap and the summary (consistency).
public struct HistoryScreen: View {
    let state: HistoryState
    @Binding var selection: String?
    @Binding var tab: Int
    @Binding var snapshotIndex: Double
    @Binding var compare: Lookback
    let actions: HistoryActions

    public init(state: HistoryState, selection: Binding<String?>, tab: Binding<Int>, snapshotIndex: Binding<Double>,
                compare: Binding<Lookback>, actions: HistoryActions) {
        self.state = state
        _selection = selection
        _tab = tab
        _snapshotIndex = snapshotIndex
        _compare = compare
        self.actions = actions
    }

    public var body: some View {
        HSplitView {
            List(selection: $selection) {
                Label("Saved changes", systemImage: "star.fill").tag(HistoryState.savedID)
                Section("Sessions") {
                    ForEach(state.sessions) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.window).scaledFont(13).lineLimit(1)
                            Text(row.subtitle).scaledFont(11).foregroundStyle(.secondary)
                        }
                        .tag(row.id)
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(minWidth: 220, idealWidth: 250, maxWidth: 320)

            Group {
                if selection == HistoryState.savedID {
                    savedList
                } else if let detail = state.detail {
                    self.detail(detail)
                } else {
                    Text("Choose a session").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, minHeight: 520)
        .relayScreen()
    }

    // MARK: Saved changes

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Saved changes").font(.title2.weight(.semibold)).padding([.horizontal, .top], 18)
            Text("Changes you starred in the large view, the recap or a session.")
                .foregroundStyle(.secondary).padding(.horizontal, 18).padding(.bottom, 8)
            if state.saved.isEmpty {
                Text("Nothing saved yet. Click ☆ next to a change to keep it here.")
                    .foregroundStyle(.secondary).padding(18)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(state.saved) { saved in
                            HStack(alignment: .firstTextBaseline) {
                                ChangeRow(saved.item, titleSize: 13, rail: false) { actions.bookmark($0, saved.sessionID) }
                                Text(saved.window).scaledFont(11).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 160)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }

    // MARK: One session

    private func detail(_ d: HistoryState.Detail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(d.window).font(.title2.weight(.semibold)).lineLimit(1)
                    Text(d.subtitle).foregroundStyle(.secondary)
                }
                Spacer()
                Menu("Export…") {
                    ForEach(state.exportFormats, id: \.self) { format in
                        Button(format.label) { actions.export(d.id, format.id) }
                    }
                }
                .fixedSize()
                Button { actions.reveal(d.id) } label: { Image(systemName: "folder") }
                    .help("Show the session's files in Finder")
                    .accessibilityLabel("Show the session's files in Finder")
            }
            Picker("", selection: $tab) {
                Text("Changes (\(d.changes.count))").tag(0)
                Text("Snapshots (\(d.snapshots.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if tab == 0 {
                if d.changes.isEmpty {
                    Text("No changes were recorded.").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(d.changes) { item in
                                ChangeRow(item, titleSize: 13, rail: false) { actions.bookmark($0, d.id) }
                            }
                        }
                    }
                }
            } else {
                inspector(d.snapshots)
            }
        }
        .padding(18)
    }

    // MARK: Snapshots

    @ViewBuilder
    private func inspector(_ snapshots: [Snapshot]) -> some View {
        if let inspection = HistoryState.inspect(snapshots, index: Int(snapshotIndex), compare: compare) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Snapshot \(inspection.index + 1) of \(snapshots.count)").monospacedDigit()
                    Text(TimeFormatting().clock(inspection.snapshot.at)).monospacedDigit().foregroundStyle(.secondary)
                    Text(inspection.snapshot.source == .text ? "read from on-screen text" : "read by the model")
                        .scaledFont(11).foregroundStyle(.secondary)
                }
                if snapshots.count > 1 {
                    Slider(value: $snapshotIndex, in: 0...Double(snapshots.count - 1), step: 1)
                        .accessibilityLabel("Snapshot")
                }
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        Text(inspection.json).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.groupFill))
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Compared with", selection: $compare) {
                            ForEach(Lookback.presets.filter { !$0.isSinceAway }, id: \.self) {
                                Text("\($0.shortLabel) earlier").tag($0)
                            }
                        }
                        .fixedSize()
                        if inspection.baseline == nil {
                            Text("Recording had not started yet.").foregroundStyle(.secondary)
                        } else if inspection.deltas.isEmpty {
                            Text("No field changed.").foregroundStyle(.secondary)
                        } else {
                            ForEach(inspection.deltas, id: \.label) { d in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Image(systemName: ImportanceStyle(d.importance).symbol).foregroundStyle(ImportanceStyle(d.importance).color)
                                        .font(.system(size: d.importance == .normal ? 6 : 10)).frame(width: 12)
                                        .accessibilityLabel(d.importance.label)
                                    Text("\(d.label): \(d.before ?? "—") → \(d.after)")
                                }
                            }
                        }
                        Spacer()
                    }
                    .frame(width: 240, alignment: .leading)
                }
            }
        } else {
            VStack {
                Text("No snapshots were recorded.").foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
}
