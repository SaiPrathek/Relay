import Foundation

/// The "welcome back" card, as plain values.
public struct RecapState: Equatable, Sendable {
    public var summary: String
    /// Changes while away, most urgent first, then newest first: triage order.
    public var during: [ChangeItem]
    public var earlier: [ChangeItem]
    public var needsAction: Int
    /// Why the view switched back, when the camera did it.
    public var reason: String?
    /// A reading of the screen was still in progress: more may arrive.
    public var stillReading = false

    public static let empty = RecapState(summary: "", during: [], earlier: [], needsAction: 0)

    public static func build(_ recap: Recap, bookmarked: Set<UUID>, cause: SwitchCause? = nil,
                             format: TimeFormatting = TimeFormatting()) -> RecapState {
        let item = { (u: RelayUpdate) in ChangeItem(u, time: format.clock(u.at, seconds: false), bookmarked: bookmarked.contains(u.id)) }
        let during = recap.during.sorted {
            $0.importance.rank != $1.importance.rank ? $0.importance.rank > $1.importance.rank : $0.at > $1.at
        }
        let action = recap.during.filter { $0.importance == .action }.count
        let hidden = recap.total - recap.during.count
        var summary = "Away \(TimeFormatting.duration(recap.returnedAt.timeIntervalSince(recap.awayAt)))"
        summary += " · \(recap.total) change\(recap.total == 1 ? "" : "s")"
        if action > 0 { summary += ", \(action) need\(action == 1 ? "s" : "") action" }
        if hidden > 0 { summary += " · \(hidden) routine condensed" }
        return RecapState(summary: summary, during: during.map(item), earlier: recap.earlier.map(item), needsAction: action,
                          reason: cause == .camera ? "Switched back because the camera saw you return" : nil)
    }
}
