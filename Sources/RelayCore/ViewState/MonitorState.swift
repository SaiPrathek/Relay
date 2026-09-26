import Foundation

/// Everything the away view shows, as plain values.
public struct MonitorState: Equatable, Sendable {
    public struct Hero: Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var importance: Importance
        public var age: String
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

        public init(lastScreenChangeAt: Date? = nil, reading: Bool = false, lastReadAt: Date? = nil,
                    lastReadFromText: Bool = false, hasProblem: Bool = false, local: Bool = true) {
            self.lastScreenChangeAt = lastScreenChangeAt
            self.reading = reading
            self.lastReadAt = lastReadAt
            self.lastReadFromText = lastReadFromText
            self.hasProblem = hasProblem
            self.local = local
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

    public static func build(appName: String, timeline: Timeline, store: SnapshotStore, awayAt: Date?,
                             lookback: Lookback, minImportance: Importance, bookmarked: Set<UUID>,
                             live: Live, glance: GlanceSizing, now: Date, cause: SwitchCause? = nil,
                             format: TimeFormatting = TimeFormatting()) -> MonitorState {
        // The session includes what was recovered from the thirty seconds before tracking.
        let sessionStart = min(timeline.trackingStartedAt ?? .distantPast,
                               timeline.updates.first { $0.beforeTracking == true }?.at ?? .distantFuture)
        let start = lookback.start(now: now, awayAt: awayAt) ?? sessionStart
        let session = timeline.updates.filter { $0.at >= sessionStart }
        let main = mainChange(session, since: start)
        let listed = DeltaEngine.updates(timeline.updates, since: sessionStart, minimum: minImportance)
        let item = { (u: RelayUpdate) in
            ChangeItem(u, time: format.clock(u.at), bookmarked: bookmarked.contains(u.id),
                       isNew: now.timeIntervalSince(u.at) < newFor)
        }
        let split = awayAt ?? now
        let deltas = Dictionary(DeltaEngine.fieldDeltas(since: start, in: store).map { (ChangeDetector.key($0.label), $0) },
                                uniquingKeysWith: { a, _ in a })
        let fields = (timeline.snapshot?.fields ?? []).map { f -> Field in
            let d = deltas[ChangeDetector.key(f.label)]
            return Field(label: f.label, value: f.value, before: d.map { $0.before ?? "" }, importance: d?.importance)
        }
        let headline: String
        if let snapshot = timeline.snapshot {
            headline = main == nil ? snapshot.headline : "Now: \(snapshot.headline)"
        } else {
            headline = "Waiting for the first reading…"
        }
        return MonitorState(
            appName: appName,
            hero: main.map { Hero(id: $0.id, title: $0.title, importance: $0.importance,
                                  age: TimeFormatting.ago($0.at, now: now)) },
            headline: headline,
            fields: fields,
            whileAway: listed.filter { $0.at >= split }.map(item),
            beforeLeaving: listed.filter { $0.at < split }.map(item),
            footer: footer(live, now: now),
            sizes: Sizes(glance),
            reason: cause.map { "Switched because \($0.reason)" },
            canUndo: cause == .camera)
    }

    /// The change to lead with: the most important one since `start`, the newest
    /// among equals; otherwise the newest change of the session.
    public static func mainChange(_ updates: [RelayUpdate], since start: Date) -> RelayUpdate? {
        updates.filter { $0.at >= start }
            .max { $0.importance.rank != $1.importance.rank ? $0.importance.rank < $1.importance.rank : $0.at < $1.at }
            ?? updates.max { $0.at < $1.at }
    }

    static func footer(_ live: Live, now: Date) -> [String] {
        var parts = ["Watching live"]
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
