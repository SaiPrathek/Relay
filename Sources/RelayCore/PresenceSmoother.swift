import Foundation

/// Turns raw camera readings (several a second) into a steady present/away signal.
///
/// A single stray detection must not reset the away timer, so the decision is made
/// over a short window: the signal changes only when most recent readings agree,
/// and otherwise holds its last value.
public struct PresenceSmoother: Sendable {
    public var window: TimeInterval
    /// Share of known readings that must agree before the signal changes.
    public var agreement: Double
    private var readings: [(at: Date, present: Bool?)] = []
    private var stable: Bool?

    public init(window: TimeInterval = 1.5, agreement: Double = 0.7) {
        self.window = window
        self.agreement = agreement
    }

    /// Adds one reading and returns the smoothed signal: nil when the camera has
    /// mostly been unable to tell.
    public mutating func add(_ present: Bool?, now: Date) -> Bool? {
        readings.append((now, present))
        readings.removeAll { now.timeIntervalSince($0.at) > window }
        let known = readings.compactMap(\.present)
        guard known.count * 2 >= readings.count, !known.isEmpty else { return nil }
        let share = Double(known.filter { $0 }.count) / Double(known.count)
        if share >= agreement { stable = true } else if share <= 1 - agreement { stable = false }
        return stable
    }

    public mutating func reset() {
        readings.removeAll()
        stable = nil
    }
}
