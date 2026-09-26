import Foundation

public enum Importance: String, Codable, Sendable, CaseIterable {
    case normal, important, action
}

/// One meaningful change Relay noticed on the watched screen.
public struct RelayUpdate: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var at: Date
    public var title: String
    public var detail: String
    public var importance: Importance
    /// The field whose change leads this update, when there is one.
    public var field: String?
    /// Seen in the thirty seconds before the user started tracking, and recovered
    /// from the rolling buffer.
    public var beforeTracking: Bool?

    public init(id: UUID = UUID(), at: Date, title: String, detail: String = "",
                importance: Importance = .normal, field: String? = nil) {
        self.id = id
        self.at = at
        self.title = title
        self.detail = detail
        self.importance = importance
        self.field = field
    }
}

public struct StatusField: Codable, Equatable, Sendable, Hashable {
    public var label: String
    public var value: String
    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// How a snapshot was read: the vision model looking at the whole window, or
/// on-device text recognition re-reading the facts the model already located.
public enum ReadSource: String, Codable, Sendable {
    case model, text
}

/// The state of the watched screen at one moment, shown in large text while monitoring.
public struct Snapshot: Codable, Equatable, Sendable {
    public var headline: String
    public var fields: [StatusField]
    public var at: Date
    public var source: ReadSource

    public init(headline: String, fields: [StatusField], at: Date, source: ReadSource = .model) {
        self.headline = headline
        self.fields = fields
        self.at = at
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        headline = try c.decode(String.self, forKey: .headline)
        fields = try c.decodeIfPresent([StatusField].self, forKey: .fields) ?? []
        at = try c.decode(Date.self, forKey: .at)
        source = try c.decodeIfPresent(ReadSource.self, forKey: .source) ?? .model
    }

    public func value(for label: String) -> String? {
        let key = ChangeDetector.key(label)
        return fields.first { ChangeDetector.key($0.label) == key }?.value
    }
}

/// History for one watched window.
///
/// Before tracking starts, Relay keeps only a thirty-second rolling buffer so the
/// moments just before the user chose to begin tracking can still be recovered.
/// Once tracking starts, everything is kept.
public struct Timeline: Equatable, Sendable {
    public static let rollingWindow: TimeInterval = 30

    public private(set) var updates: [RelayUpdate] = []
    public private(set) var snapshot: Snapshot?
    public private(set) var trackingStartedAt: Date?

    public init() {}

    public var isTracking: Bool { trackingStartedAt != nil }

    public mutating func record(_ update: RelayUpdate, now: Date) {
        guard !updates.contains(where: { $0.id == update.id }) else { return }
        updates.append(update)
        updates.sort { $0.at < $1.at }
        prune(now: now)
    }

    public mutating func setSnapshot(_ snapshot: Snapshot) {
        // A late observation must not replace a newer state.
        if let current = self.snapshot, current.at > snapshot.at { return }
        self.snapshot = snapshot
    }

    /// Drops buffered updates older than the rolling window while not tracking.
    public mutating func prune(now: Date) {
        guard !isTracking else { return }
        let cutoff = now.addingTimeInterval(-Self.rollingWindow)
        updates.removeAll { $0.at < cutoff }
    }

    /// Starts keeping everything. What the rolling buffer holds (the last thirty
    /// seconds) is kept and marked as recovered from before tracking.
    public mutating func startTracking(at now: Date) {
        prune(now: now)
        trackingStartedAt = now
        for i in updates.indices where updates[i].at < now { updates[i].beforeTracking = true }
    }

    /// Stops tracking and returns to the rolling buffer.
    public mutating func stopTracking(at now: Date) {
        trackingStartedAt = nil
        prune(now: now)
    }

    public mutating func reset() {
        self = Timeline()
    }

    /// Updates captured by the rolling buffer before tracking began.
    public var beforeTracking: [RelayUpdate] {
        guard let start = trackingStartedAt else { return updates }
        return updates.filter { $0.at < start }
    }
}
