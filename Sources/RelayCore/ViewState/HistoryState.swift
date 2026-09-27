import Foundation

/// Everything the History window shows, as plain values.
public struct HistoryState: Equatable, Sendable {
    public static let savedID = "saved"

    public struct SessionRow: Identifiable, Equatable, Sendable {
        public var id: String
        public var window: String
        public var subtitle: String
        public init(id: String, window: String, subtitle: String) {
            self.id = id
            self.window = window
            self.subtitle = subtitle
        }
    }

    public struct SavedItem: Identifiable, Equatable, Sendable {
        public var id: UUID { item.id }
        public var item: ChangeItem
        public var sessionID: String
        public var window: String
        public init(item: ChangeItem, sessionID: String, window: String) {
            self.item = item
            self.sessionID = sessionID
            self.window = window
        }
    }

    public struct Detail: Equatable, Sendable {
        public var id: String
        public var window: String
        public var subtitle: String
        /// Newest first.
        public var changes: [ChangeItem]
        public var snapshots: [Snapshot]
        public init(id: String, window: String, subtitle: String, changes: [ChangeItem], snapshots: [Snapshot]) {
            self.id = id
            self.window = window
            self.subtitle = subtitle
            self.changes = changes
            self.snapshots = snapshots
        }
    }

    public var sessions: [SessionRow]
    public var saved: [SavedItem]
    /// The selected session, when one is selected and loaded.
    public var detail: Detail?
    /// Export formats as (id, label).
    public var exportFormats: [ExportChoice]

    public struct ExportChoice: Hashable, Sendable {
        public var id: String
        public var label: String
        public init(id: String, label: String) {
            self.id = id
            self.label = label
        }
    }

    public init(sessions: [SessionRow], saved: [SavedItem], detail: Detail?, exportFormats: [ExportChoice]) {
        self.sessions = sessions
        self.saved = saved
        self.detail = detail
        self.exportFormats = exportFormats
    }

    /// The snapshot inspector: the chosen snapshot, the one `compare` earlier, and what changed.
    public struct Inspection: Equatable, Sendable {
        public var index: Int
        public var snapshot: Snapshot
        public var baseline: Snapshot?
        public var deltas: [DeltaEngine.FieldDelta]
        public var json: String
    }

    public static func inspect(_ snapshots: [Snapshot], index: Int, compare: Lookback) -> Inspection? {
        guard !snapshots.isEmpty else { return nil }
        let i = min(max(0, index), snapshots.count - 1)
        let snap = snapshots[i]
        let baseline = snapshots.last { $0.at <= snap.at.addingTimeInterval(-compare.seconds) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let json = (try? encoder.encode(snap)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return Inspection(index: i, snapshot: snap, baseline: baseline,
                          deltas: DeltaEngine.fieldDeltas(from: baseline, to: snap), json: json)
    }
}
