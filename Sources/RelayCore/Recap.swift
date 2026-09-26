import Foundation

/// What Relay shows when the user returns to the detailed view.
public struct Recap: Equatable, Sendable {
    /// Updates from the thirty seconds before the user looked away, for context.
    public var earlier: [RelayUpdate]
    /// The condensed set of changes while the user was away.
    public var during: [RelayUpdate]
    /// How many updates happened while away, before condensing.
    public var total: Int
    public var awayAt: Date
    public var returnedAt: Date

    public var isEmpty: Bool { total == 0 }

    /// Builds a recap. Important and action updates are always kept; of the routine
    /// updates, only the most recent one is kept because it supersedes the rest.
    public init(updates: [RelayUpdate], awayAt: Date, returnedAt: Date) {
        self.awayAt = awayAt
        self.returnedAt = returnedAt
        earlier = updates.filter {
            $0.at >= awayAt.addingTimeInterval(-Timeline.rollingWindow) && $0.at < awayAt
        }
        let away = updates.filter { $0.at >= awayAt && $0.at <= returnedAt }
        total = away.count
        let lastRoutine = away.last { $0.importance == .normal }
        during = away.filter { $0.importance != .normal || $0.id == lastRoutine?.id }
    }
}
