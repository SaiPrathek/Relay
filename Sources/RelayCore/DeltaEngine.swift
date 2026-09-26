import Foundation

/// How far back the monitoring view looks for changes.
public struct Lookback: Hashable, Codable, Sendable {
    /// Zero means "since I stepped away".
    public var seconds: TimeInterval

    public init(seconds: TimeInterval) { self.seconds = max(0, seconds) }

    public static let sinceAway = Lookback(seconds: 0)
    public static let presets: [Lookback] = [10, 30, 60, 300, 900].map(Lookback.init(seconds:)) + [.sinceAway]

    public var isSinceAway: Bool { seconds == 0 }

    public var label: String {
        if isSinceAway { return "Since I stepped away" }
        if seconds < 60 { return "Last \(Int(seconds)) s" }
        return "Last \(Int(seconds / 60)) min"
    }

    public var shortLabel: String {
        if isSinceAway { return "Away" }
        return seconds < 60 ? "\(Int(seconds))s" : "\(Int(seconds / 60))m"
    }

    /// The start of the window, or nil when it is "since away" and the user is here.
    public func start(now: Date, awayAt: Date?) -> Date? {
        isSinceAway ? awayAt : now.addingTimeInterval(-seconds)
    }
}

extension Importance {
    public var rank: Int {
        switch self {
        case .normal: 0
        case .important: 1
        case .action: 2
        }
    }
}

/// Changes across a stretch of the snapshot history.
public enum DeltaEngine {
    public struct FieldDelta: Equatable, Sendable {
        public var label: String
        /// The value at the start of the window; nil when the field did not exist yet.
        public var before: String?
        public var after: String
        public var importance: Importance
    }

    /// Net change of each field between two snapshots, ignoring formatting. Values
    /// that changed and changed back do not appear.
    public static func fieldDeltas(from old: Snapshot?, to new: Snapshot?) -> [FieldDelta] {
        guard let old, let new else { return [] }
        return new.fields.compactMap { field in
            let before = old.value(for: field.label)
            if let before, ChangeDetector.normalize(before) == ChangeDetector.normalize(field.value) { return nil }
            return FieldDelta(label: field.label, before: before, after: field.value,
                              importance: ChangeDetector.importance(label: field.label, value: field.value))
        }
    }

    /// Net field changes from `start` until the latest snapshot.
    public static func fieldDeltas(since start: Date, in store: SnapshotStore) -> [FieldDelta] {
        // Before the first reading, compare against the first reading itself.
        fieldDeltas(from: store.state(at: start) ?? store.history.first, to: store.current)
    }

    /// The updates in a window, newest first, at or above `minimum` importance.
    /// Routine updates to the same field (a price ticking) are merged into one that
    /// spans the window, e.g. "Price: $182.40 → $185.23 · 12 updates"; important and
    /// action updates are always kept one by one.
    public static func updates(_ updates: [RelayUpdate], since start: Date,
                               minimum: Importance = .normal, condense: Bool = true) -> [RelayUpdate] {
        let inWindow = updates.filter { $0.at >= start && $0.importance.rank >= minimum.rank }.sorted { $0.at < $1.at }
        guard condense else { return inWindow.reversed() }
        var result: [RelayUpdate] = []
        var routine: [String: [RelayUpdate]] = [:]
        for update in inWindow {
            if update.importance == .normal, let field = update.field {
                routine[ChangeDetector.key(field), default: []].append(update)
            } else {
                result.append(update)
            }
        }
        for (_, group) in routine {
            guard group.count > 1, let first = group.first, var last = group.last else {
                result.append(contentsOf: group)
                continue
            }
            let from = first.title.range(of: ": ").flatMap { r in
                first.title[r.upperBound...].components(separatedBy: " → ").first
            }
            let to = last.title.components(separatedBy: " → ").last
            if let field = last.field, let from, let to {
                last.title = "\(field): \(from) → \(to)"
            }
            last.detail = "\(group.count) updates"
            result.append(last)
        }
        return result.sorted { $0.at > $1.at }
    }
}
