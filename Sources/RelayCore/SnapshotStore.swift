import Foundation

/// The history of committed snapshots for one watched window.
///
/// Readings from the vision model are trusted and committed at once. A value read
/// by text recognition is committed only after `requiredReads` consecutive reads
/// agree, so a half-drawn page or a misread character never becomes an update.
public struct SnapshotStore: Sendable {
    public struct Commit: Equatable, Sendable {
        public var previous: Snapshot?
        public var current: Snapshot
        public var updates: [RelayUpdate]
    }

    public struct TextResult: Equatable, Sendable {
        public var commit: Commit?
        /// Some changed values are waiting for another agreeing read.
        public var pending: Bool
        /// Fields that could not be read this time.
        public var failed: [String]
    }

    public var requiredReads: Int
    /// How long snapshots are kept in memory. Sessions keep the full history on disk.
    public var retention: TimeInterval
    public private(set) var history: [Snapshot] = []
    private var pending: [String: (value: String, count: Int)] = [:]
    /// When text recognition last changed each field, so an older model reading that
    /// arrives later does not undo it.
    private var textChangedAt: [String: Date] = [:]

    public init(requiredReads: Int = 2, retention: TimeInterval = 1800) {
        self.requiredReads = max(1, requiredReads)
        self.retention = retention
    }

    public var current: Snapshot? { history.last }

    /// The committed state as it was at `date`, or nil before the first reading.
    public func state(at date: Date) -> Snapshot? {
        history.last { $0.at <= date }
    }

    /// Commits a vision model reading of a frame captured at `snapshot.at`.
    public mutating func commitModel(_ snapshot: Snapshot, described: [ScreenObservation.Change] = [],
                                     now: Date = Date()) -> Commit {
        let previous = current
        var next = snapshot
        next.source = .model
        // Keep values text recognition found after this frame was captured.
        if let previous {
            for i in next.fields.indices {
                let key = ChangeDetector.key(next.fields[i].label)
                if let changed = textChangedAt[key], changed > snapshot.at, let newer = previous.value(for: key) {
                    next.fields[i].value = newer
                }
            }
            next.at = max(snapshot.at, previous.at)
        }
        pending.removeAll()
        let updates = ChangeDetector.updates(previous: previous, current: next, described: described, at: snapshot.at)
        append(next, now: now)
        return Commit(previous: previous, current: next, updates: updates)
    }

    /// Takes values re-read by text recognition, keyed by field key; nil means the
    /// field could not be read.
    public mutating func ingestText(_ reads: [String: String?], at date: Date) -> TextResult {
        guard let previous = current else { return TextResult(commit: nil, pending: false, failed: []) }
        var changed: [String: String] = [:]
        var failed: [String] = []
        for (key, read) in reads {
            guard let value = read else {
                failed.append(key)
                continue
            }
            guard let old = previous.value(for: key) else { continue }
            if Layout.normalize(value) == Layout.normalize(old) {
                pending[key] = nil
                continue
            }
            var count = 1
            if let candidate = pending[key], Layout.normalize(candidate.value) == Layout.normalize(value) {
                count = candidate.count + 1
            }
            if count >= requiredReads {
                changed[key] = value
                pending[key] = nil
            } else {
                pending[key] = (value, count)
            }
        }
        guard !changed.isEmpty else {
            return TextResult(commit: nil, pending: !pending.isEmpty, failed: failed.sorted())
        }
        var next = previous
        next.at = max(date, previous.at)
        next.source = .text
        for i in next.fields.indices {
            let key = ChangeDetector.key(next.fields[i].label)
            guard let value = changed[key] else { continue }
            next.headline = Self.replacing(next.fields[i].value, with: value, in: next.headline)
            next.fields[i].value = value
            textChangedAt[key] = date
        }
        let updates = ChangeDetector.updates(previous: previous, current: next, described: [], at: date)
        append(next, now: date)
        return TextResult(commit: Commit(previous: previous, current: next, updates: updates),
                          pending: !pending.isEmpty, failed: failed.sorted())
    }

    public mutating func reset() {
        history.removeAll()
        pending.removeAll()
        textChangedAt.removeAll()
    }

    private mutating func append(_ snapshot: Snapshot, now: Date) {
        history.append(snapshot)
        // Keep the last snapshot before the cutoff, so state(at: cutoff) still works.
        let cutoff = now.addingTimeInterval(-retention)
        if let keep = history.lastIndex(where: { $0.at <= cutoff }), keep > 0 {
            history.removeFirst(keep)
        }
    }

    /// Keeps a model-written headline current: "Gate B12 · Delayed" becomes
    /// "Gate B18 · Delayed" when the gate field changes.
    static func replacing(_ old: String, with new: String, in headline: String) -> String {
        guard !old.isEmpty, let range = headline.range(of: old, options: .caseInsensitive) else { return headline }
        return headline.replacingCharacters(in: range, with: new)
    }
}
