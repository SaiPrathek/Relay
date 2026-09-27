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
    var doneLabel = "Done"

    private var info: SessionInfo { sessions.sessions.first { $0.id == summary.id } ?? summary.info }

    var body: some View {
        SummaryScreen(state: SummaryState.build(window: info.window, app: info.app, duration: info.duration,
                                                updates: summary.updates, bookmarks: Set(info.bookmarks)),
                      onBookmark: { sessions.toggleBookmark($0, in: info.id) }, openHistory: openHistory, done: done,
                      doneLabel: doneLabel) {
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
    @Published var selection: String? = HistoryState.savedID
    @Published var tab = 0
    @Published var snapshotIndex = 0.0
    @Published var compare = Lookback(seconds: 30)
    @Published private(set) var snapshots: [Snapshot] = []
    @Published private(set) var changes: [RelayUpdate] = []
    @Published private(set) var saved: [(session: SessionInfo, update: RelayUpdate)] = []

    func loadSaved(_ sessions: SessionStore) {
        saved = sessions.saved()
    }

    func load(_ sessions: SessionStore) {
        loadSaved(sessions)
        guard let id = selection, id != HistoryState.savedID else { return }
        snapshots = sessions.snapshots(of: id)
        changes = sessions.changes(of: id)
        snapshotIndex = Double(max(0, snapshots.count - 1))
    }
}

/// Connects the History screen to the saved sessions.
struct HistoryView: View {
    @ObservedObject var sessions: SessionStore
    @ObservedObject var settings: Settings
    let export: (SessionInfo, ExportFormat) -> Void
    @StateObject private var form = HistoryForm()

    var body: some View {
        HistoryScreen(state: state, selection: $form.selection, tab: $form.tab, snapshotIndex: $form.snapshotIndex,
                      compare: $form.compare, actions: HistoryActions(
                          bookmark: { id, session in sessions.toggleBookmark(id, in: session) },
                          export: { id, format in
                              if let info = sessions.sessions.first(where: { $0.id == id }), let f = ExportFormat(rawValue: format) {
                                  export(info, f)
                              }
                          },
                          reveal: { id in NSWorkspace.shared.activateFileViewerSelecting([sessions.folder(id)]) }))
            .environment(\.textScale, settings.textScale)
            .onAppear { sessions.reload(); form.load(sessions) }
            .onChange(of: form.selection) { form.load(sessions) }
            // Saved items are read from disk only when the list of sessions or bookmarks changes,
            // not on every recorded change.
            .onChange(of: sessions.sessions.map(\.bookmarks)) { form.loadSaved(sessions) }
    }

    private var state: HistoryState {
        let clock = TimeFormatting()
        let detail = sessions.sessions.first { $0.id == form.selection }.map { info in
            HistoryState.Detail(
                id: info.id, window: info.window,
                subtitle: "\(info.app) · \(info.startedAt.formatted(date: .abbreviated, time: .standard)) · \(SessionStore.duration(info.duration))\(info.endedAt == nil ? " · recording" : "") · \(info.participant), \(info.condition)",
                changes: form.changes.reversed().map { ChangeItem($0, time: clock.clock($0.at), bookmarked: info.bookmarks.contains($0.id)) },
                snapshots: form.snapshots)
        }
        return HistoryState(
            sessions: sessions.sessions.map {
                .init(id: $0.id, window: $0.window,
                      subtitle: "\($0.startedAt.formatted(date: .abbreviated, time: .shortened)) · \($0.changeCount) changes")
            },
            saved: form.saved.map { .init(item: ChangeItem($0.update, time: clock.clock($0.update.at), bookmarked: true),
                                          sessionID: $0.session.id, window: $0.session.window) },
            detail: detail,
            exportFormats: ExportFormat.allCases.map { .init(id: $0.rawValue, label: $0.label) })
    }
}
