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
    /// When each field last changed, to spot fields that change all the time (a
    /// ticking timer or a "Thinking…" status) and keep them from raising alerts.
    private var changeTimes: [String: [Date]] = [:]
    /// Changes within `volatileWindow` that make a field volatile.
    public static let volatileChanges = 3
    public static let volatileWindow: TimeInterval = 60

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
    /// `onScreen` is the text recognised in the same frame: a model value that merely
    /// rephrases a value still visible there ("52 s" for "52s") keeps the exact text.
    public mutating func commitModel(_ snapshot: Snapshot, described: [ScreenObservation.Change] = [],
                                     onScreen: [String] = [], now: Date = Date()) -> Commit {
        let previous = current
        var next = snapshot
        next.source = .model
        let visible = onScreen.map(Layout.normalize)
        if let previous {
            // Keep labels stable: a new label whose value matches a field that just
            // disappeared is that field under a new name ("Status" → "State").
            let nowKeys = Set(next.fields.map { ChangeDetector.key($0.label) })
            let orphans = previous.fields.filter { !nowKeys.contains(ChangeDetector.key($0.label)) }
            for i in next.fields.indices where previous.value(for: next.fields[i].label) == nil {
                if let twin = orphans.first(where: { TextSimilarity.sameLine($0.value, next.fields[i].value, threshold: 0.7) }) {
                    next.fields[i].label = twin.label
                }
            }
            for i in next.fields.indices {
                let key = ChangeDetector.key(next.fields[i].label)
                guard let old = previous.value(for: key) else { continue }
                // Keep values text recognition found after this frame was captured.
                if let changed = textChangedAt[key], changed > snapshot.at {
                    next.fields[i].value = old
                    continue
                }
                let o = Layout.normalize(TextSimilarity.strippingTimestamp(old))
                let n = Layout.normalize(TextSimilarity.strippingTimestamp(next.fields[i].value))
                if o == n || (!o.isEmpty && visible.contains { $0.contains(o) } && TextSimilarity.similarity(o, n) >= 0.6) {
                    next.fields[i].value = old
                }
            }
            next.at = max(snapshot.at, previous.at)
        }
        pending.removeAll()
        let updates = settle(ChangeDetector.updates(previous: previous, current: next, described: described, at: snapshot.at),
                             previous: previous, next: next, at: snapshot.at)
        append(next, now: now)
        return Commit(previous: previous, current: next, updates: updates)
    }

    /// Records which fields changed and caps the importance of updates led by a
    /// volatile field, unless the new value itself calls for action.
    mutating func settle(_ updates: [RelayUpdate], previous: Snapshot?, next: Snapshot, at date: Date) -> [RelayUpdate] {
        guard let previous else { return updates }
        for field in next.fields {
            let key = ChangeDetector.key(field.label)
            guard let old = previous.value(for: key), ChangeDetector.normalize(old) != ChangeDetector.normalize(field.value)
            else { continue }
            changeTimes[key, default: []].append(date)
            changeTimes[key]!.removeAll { date.timeIntervalSince($0) > Self.volatileWindow }
        }
        return updates.map { update in
            // The cap is for a ticking value (a minute, a price); a value that is a milestone
            // by its own words ("26'" → "Half time") keeps its importance.
            guard let field = update.field, isVolatile(field), update.importance == .important,
                  ChangeDetector.importance(label: "", value: next.value(for: field) ?? "") == .normal else { return update }
            var u = update
            u.importance = .normal
            return u
        }
    }

    /// Whether a field has changed at least `volatileChanges` times in the last minute.
    public func isVolatile(_ label: String) -> Bool {
        (changeTimes[ChangeDetector.key(label)]?.count ?? 0) >= Self.volatileChanges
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
        let updates = settle(ChangeDetector.updates(previous: previous, current: next, described: [], at: date),
                             previous: previous, next: next, at: date)
        append(next, now: date)
        return TextResult(commit: Commit(previous: previous, current: next, updates: updates),
                          pending: !pending.isEmpty, failed: failed.sorted())
    }

    public mutating func reset() {
        history.removeAll()
        pending.removeAll()
        textChangedAt.removeAll()
        changeTimes.removeAll()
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
