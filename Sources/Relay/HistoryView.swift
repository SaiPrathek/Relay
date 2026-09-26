import AppKit
import RelayCore
import RelayUI
import SwiftUI

/// Shown when recording stops, so Stop has a visible result.
struct SummaryHost: View {
    let summary: SessionSummary
    @ObservedObject var sessions: SessionStore
    let export: (SessionInfo, ExportFormat) -> Void
    let openHistory: () -> Void
    let done: () -> Void

    private var info: SessionInfo { sessions.sessions.first { $0.id == summary.id } ?? summary.info }

    var body: some View {
        SummaryScreen(state: SummaryState.build(window: info.window, app: info.app, duration: info.duration,
                                                updates: summary.updates, bookmarks: Set(info.bookmarks)),
                      onBookmark: { sessions.toggleBookmark($0, in: info.id) }, openHistory: openHistory, done: done) {
            Menu("Export…") {
                ForEach(ExportFormat.allCases, id: \.self) { format in
                    Button(format.label) { export(info, format) }
                }
            }
            .fixedSize()
        }
    }
}

/// Selection and loaded data for the History window (the Command Line Tools lack
/// SwiftUI's @State macro plugin).
@MainActor
final class HistoryForm: ObservableObject {
    static let saved = "saved"
    @Published var selection: String? = HistoryForm.saved
    @Published var tab = 0
    @Published var snapshotIndex = 0.0
    @Published var compare = Lookback(seconds: 30)
    @Published private(set) var snapshots: [Snapshot] = []
    @Published private(set) var changes: [RelayUpdate] = []

    func load(_ sessions: SessionStore) {
        guard let id = selection, id != Self.saved else { return }
        snapshots = sessions.snapshots(of: id)
        changes = sessions.changes(of: id)
        snapshotIndex = Double(max(0, snapshots.count - 1))
    }
}

struct HistoryView: View {
    @ObservedObject var sessions: SessionStore
    let export: (SessionInfo, ExportFormat) -> Void
    @StateObject private var form = HistoryForm()

    var body: some View {
        HSplitView {
            List(selection: $form.selection) {
                Label("Saved changes", systemImage: "star.fill").tag(HistoryForm.saved)
                Section("Sessions") {
                    ForEach(sessions.sessions) { info in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(info.window).lineLimit(1)
                            Text("\(info.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(info.changeCount) changes")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(info.id)
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(minWidth: 220, idealWidth: 250, maxWidth: 320)

            Group {
                if form.selection == HistoryForm.saved {
                    savedList
                } else if let info = sessions.sessions.first(where: { $0.id == form.selection }) {
                    detail(info)
                } else {
                    Text("Choose a session").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, minHeight: 520)
        .onAppear { sessions.reload(); form.load(sessions) }
        .onChange(of: form.selection) { form.load(sessions) }
    }

    // MARK: Saved changes

    private var savedList: some View {
        let saved = sessions.saved()
        return VStack(alignment: .leading, spacing: 0) {
            Text("Saved changes").font(.title2.weight(.semibold)).padding([.horizontal, .top], 18)
            Text("Changes you starred in the large view, the recap or a session.")
                .foregroundStyle(.secondary).padding(.horizontal, 18).padding(.bottom, 8)
            if saved.isEmpty {
                Text("Nothing saved yet. Click ☆ next to a change to keep it here.")
                    .foregroundStyle(.secondary).padding(18)
                Spacer()
            } else {
                List(saved, id: \.update.id) { item in
                    HStack(alignment: .firstTextBaseline) {
                        changeRow(item.update, bookmarked: true, session: item.session.id)
                        Text(item.session.window).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 160)
                    }
                }
            }
        }
    }

    // MARK: One session

    private func detail(_ info: SessionInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.window).font(.title2.weight(.semibold)).lineLimit(1)
                    Text("\(info.app) · \(info.startedAt.formatted(date: .abbreviated, time: .standard)) · \(SessionStore.duration(info.duration))\(info.endedAt == nil ? " · recording" : "") · \(info.participant), \(info.condition)")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu("Export…") {
                    ForEach(ExportFormat.allCases, id: \.self) { format in
                        Button(format.label) { export(info, format) }
                    }
                }
                .fixedSize()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([sessions.folder(info.id)])
                } label: {
                    Image(systemName: "folder")
                }
                .help("Show the session's files in Finder")
            }
            Picker("", selection: $form.tab) {
                Text("Changes (\(form.changes.count))").tag(0)
                Text("Snapshots (\(form.snapshots.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if form.tab == 0 {
                if form.changes.isEmpty {
                    Text("No changes were recorded.").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    List(form.changes.reversed()) { update in
                        changeRow(update, bookmarked: info.bookmarks.contains(update.id), session: info.id)
                    }
                }
            } else {
                snapshotInspector
            }
        }
        .padding(18)
    }

    private func changeRow(_ update: RelayUpdate, bookmarked: Bool, session: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: ImportanceStyle(update.importance).symbol).foregroundStyle(ImportanceStyle(update.importance).color)
                .font(.system(size: update.importance == .normal ? 6 : 11)).frame(width: 14).accessibilityLabel(update.importance.label)
            Text(update.at.formatted(.dateTime.hour().minute().second())).monospacedDigit().foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(update.title)
                if !update.detail.isEmpty { Text(update.detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            BookmarkButton(on: bookmarked) { sessions.toggleBookmark(update.id, in: session) }
        }
    }

    // MARK: Snapshots

    private var snapshotInspector: some View {
        let snaps = form.snapshots
        return VStack(alignment: .leading, spacing: 10) {
            if snaps.isEmpty {
                Text("No snapshots were recorded.").foregroundStyle(.secondary)
                Spacer()
            } else {
                let index = min(Int(form.snapshotIndex), snaps.count - 1)
                let snap = snaps[index]
                let baseline = snaps.last { $0.at <= snap.at.addingTimeInterval(-form.compare.seconds) }
                let deltas = DeltaEngine.fieldDeltas(from: baseline, to: snap)
                HStack {
                    Text("Snapshot \(index + 1) of \(snaps.count)").monospacedDigit()
                    Text(snap.at.formatted(.dateTime.hour().minute().second())).monospacedDigit().foregroundStyle(.secondary)
                    Text(snap.source == .text ? "read from on-screen text" : "read by the model")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if snaps.count > 1 {
                    Slider(value: $form.snapshotIndex, in: 0...Double(snaps.count - 1), step: 1)
                }
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        Text(json(snap)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Compared with", selection: $form.compare) {
                            ForEach(Lookback.presets.filter { !$0.isSinceAway }, id: \.self) {
                                Text("\($0.shortLabel) earlier").tag($0)
                            }
                        }
                        .fixedSize()
                        if baseline == nil {
                            Text("Recording had not started yet.").foregroundStyle(.secondary)
                        } else if deltas.isEmpty {
                            Text("No field changed.").foregroundStyle(.secondary)
                        } else {
                            ForEach(deltas, id: \.label) { d in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Image(systemName: ImportanceStyle(d.importance).symbol).foregroundStyle(ImportanceStyle(d.importance).color)
                                        .font(.system(size: d.importance == .normal ? 6 : 10)).frame(width: 12)
                                    Text("\(d.label): \(d.before ?? "—") → \(d.after)")
                                }
                            }
                        }
                        Spacer()
                    }
                    .frame(width: 240, alignment: .leading)
                }
            }
        }
    }

    private func json(_ snapshot: Snapshot) -> String {
        (try? SessionStore.prettyEncoder.encode(snapshot)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
