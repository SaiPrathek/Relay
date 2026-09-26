import Foundation

/// Everything the away view shows, as plain values.
public struct MonitorState: Equatable, Sendable {
    public struct Hero: Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var importance: Importance
        public var age: String
        /// Nothing changed in the lookback; this is the last change, possibly long ago.
        public var isOld: Bool
    }

    public struct Field: Equatable, Sendable, Identifiable {
        public var id: String { label }
        public var label: String
        public var value: String
        /// The value at the start of the lookback, when it changed; "" when the field is new.
        public var before: String?
        public var importance: Importance?
    }

    /// What the footer says about the pipeline.
    public struct Live: Equatable, Sendable {
        public var lastScreenChangeAt: Date?
        public var reading: Bool
        public var lastReadAt: Date?
        public var lastReadFromText: Bool
        public var hasProblem: Bool
        public var local: Bool
        /// The problem to show when reading has stopped (e.g. "Ollama is not running").
        public var problem: String?
        /// A full check is due at least this often; a read older than that is stale.
        public var fullCheck: TimeInterval

        public init(lastScreenChangeAt: Date? = nil, reading: Bool = false, lastReadAt: Date? = nil,
                    lastReadFromText: Bool = false, hasProblem: Bool = false, local: Bool = true,
                    problem: String? = nil, fullCheck: TimeInterval = 120) {
            self.lastScreenChangeAt = lastScreenChangeAt
            self.reading = reading
            self.lastReadAt = lastReadAt
            self.lastReadFromText = lastReadFromText
            self.hasProblem = hasProblem || problem != nil
            self.local = local
            self.problem = problem
            self.fullCheck = fullCheck
        }
    }

    public var appName: String
    public var hero: Hero?
    /// The current status line ("Now: …"), or the waiting message.
    public var headline: String
    public var fields: [Field]
    public var whileAway: [ChangeItem]
    public var beforeLeaving: [ChangeItem]
    public var footer: [String]
    public var sizes: Sizes
    /// Why the view switched, e.g. "Switched because the camera didn't see you at the screen".
    public var reason: String?
    /// The camera switched: offer "I'm still here".
    public var canUndo: Bool
    /// Shown large when the view may be out of date, e.g. "Not updating: Ollama is not running".
    public var stale: String?
    /// What the list shows, e.g. "All changes" or "Important and up · 4 routine hidden".
    public var scope: String
    /// Changes hidden by the importance filter.
    public var hiddenByFilter: Int
    /// Earlier changes beyond the list's limit (all are in History).
    public var more: Int
    /// Fields beyond the six shown.
    public var moreFields: Int
    /// Changes since the user stepped away (unseen).
    public var newCount: Int

    public struct Sizes: Equatable, Sendable {
        public var hero: Double
        public var body: Double
        public var caption: Double
        public init(_ g: GlanceSizing) {
            hero = g.hero
            body = g.body
            caption = g.caption
        }
    }

    /// How long a change counts as new and is highlighted.
    public static let newFor: TimeInterval = 10

    /// Rows in "Before you left"; the rest are counted and are in History.
    public static let listLimit = 20
    public static let fieldLimit = 6

    public static func build(appName: String, timeline: Timeline, store: SnapshotStore, awayAt: Date?,
                             lookback: Lookback, minImportance: Importance, bookmarked: Set<UUID>,
                             live: Live, glance: GlanceSizing, now: Date, cause: SwitchCause? = nil,
                             format: TimeFormatting = TimeFormatting()) -> MonitorState {
        // The session includes what was recovered from the thirty seconds before tracking.
        let sessionStart = min(timeline.trackingStartedAt ?? .distantPast,
                               timeline.updates.first { $0.beforeTracking == true }?.at ?? .distantFuture)
        // The lookback decides the main change and the "was" values; the list keeps the
        // whole session, so nothing seen earlier disappears.
        let start = lookback.start(now: now, awayAt: awayAt) ?? sessionStart
        let session = timeline.updates.filter { $0.at >= sessionStart }
        let main = mainChange(session, since: start)
        let listed = DeltaEngine.updates(timeline.updates, since: sessionStart, minimum: minImportance)
        let allListed = minImportance == .normal ? listed : DeltaEngine.updates(timeline.updates, since: sessionStart)
        let item = { (u: RelayUpdate) in
            // New means not yet seen: since the user stepped away (or, while here, just now).
            ChangeItem(u, time: format.clock(u.at), bookmarked: bookmarked.contains(u.id),
                       isNew: awayAt.map { u.at >= $0 } ?? (now.timeIntervalSince(u.at) < newFor))
        }
        let split = awayAt ?? now
        let deltas = Dictionary(DeltaEngine.fieldDeltas(since: start, in: store).map { (ChangeDetector.key($0.label), $0) },
                                uniquingKeysWith: { a, _ in a })
        // Changed and important fields first, so the cap never hides what moved.
        let allFields = (timeline.snapshot?.fields ?? []).enumerated().map { i, f -> (Int, Field) in
            let d = deltas[ChangeDetector.key(f.label)]
            return (i, Field(label: f.label, value: f.value, before: d.map { $0.before ?? "" }, importance: d?.importance))
        }
        let fields = allFields.sorted { ($0.1.before == nil ? 1 : 0, $0.0) < ($1.1.before == nil ? 1 : 0, $1.0) }
            .prefix(fieldLimit).sorted { $0.0 < $1.0 }.map(\.1)
        let headline: String
        if let snapshot = timeline.snapshot {
            headline = main == nil ? snapshot.headline : "Now: \(snapshot.headline)"
        } else {
            headline = "Waiting for the first reading…"
        }
        let before = listed.filter { $0.at < split }
        let hidden = allListed.count - listed.count
        var scope = lookback.isSinceAway ? "Main change since you left" : "Main change from the \(lookback.label.lowercased())"
        scope += minImportance == .normal ? " · all changes listed" : " · \(minImportance.label.lowercased()) and up listed"
        return MonitorState(
            appName: appName,
            hero: main.map { Hero(id: $0.id, title: $0.title, importance: $0.importance,
                                  age: TimeFormatting.ago($0.at, now: now), isOld: $0.at < start) },
            headline: headline,
            fields: fields,
            whileAway: listed.filter { $0.at >= split }.map(item),
            beforeLeaving: before.prefix(listLimit).map(item),
            footer: footer(live, now: now),
            sizes: Sizes(glance),
            reason: cause.map { "Switched because \($0.reason)" },
            canUndo: cause == .camera,
            stale: stale(live, now: now),
            scope: scope,
            hiddenByFilter: hidden,
            more: max(0, before.count - listLimit),
            moreFields: max(0, allFields.count - fieldLimit),
            newCount: awayAt.map { a in listed.filter { $0.at >= a }.count } ?? 0)
    }

    /// Why the view may be out of date, or nil when it is live.
    static func stale(_ live: Live, now: Date) -> String? {
        if let problem = live.problem { return "Not updating: \(problem)" }
        guard !live.reading, let read = live.lastReadAt else { return nil }
        let quiet = now.timeIntervalSince(read)
        // The screen changed since the last read and no read followed for a long time.
        if let changed = live.lastScreenChangeAt, changed > read, quiet > live.fullCheck * 1.5 {
            return "May be out of date: last read \(TimeFormatting.ago(read, now: now))"
        }
        return nil
    }

    /// The change to lead with: the most important one since `start`, the newest
    /// among equals; otherwise the newest change of the session.
    public static func mainChange(_ updates: [RelayUpdate], since start: Date) -> RelayUpdate? {
        updates.filter { $0.at >= start }
            .max { $0.importance.rank != $1.importance.rank ? $0.importance.rank < $1.importance.rank : $0.at < $1.at }
            ?? updates.max { $0.at < $1.at }
    }

    static func footer(_ live: Live, now: Date) -> [String] {
        var parts = [stale(live, now: now) == nil ? "Watching live" : "Not live"]
        if let changed = live.lastScreenChangeAt { parts.append("screen changed \(TimeFormatting.ago(changed, now: now))") }
        if live.reading {
            parts.append("reading…")
        } else if let read = live.lastReadAt {
            parts.append("read \(TimeFormatting.ago(read, now: now)) from \(live.lastReadFromText ? "on-screen text" : "the model")")
        }
        if live.hasProblem { parts.append("see the Relay bar") }
        parts.append(live.local ? "on this Mac, not verified" : "by Claude, not verified")
        return parts
    }
}
