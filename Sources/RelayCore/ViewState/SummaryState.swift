import Foundation

/// What Stop shows: the session that was just saved.
public struct SummaryState: Equatable, Sendable {
    public var window: String
    public var app: String
    public var duration: String
    public var changes: Int
    public var important: Int
    public var needsAction: Int
    public var saved: Int
    /// Important changes and saved ones, newest first, at most eight.
    public var highlights: [ChangeItem]

    public static func build(window: String, app: String, duration: TimeInterval, updates: [RelayUpdate],
                             bookmarks: Set<UUID>, format: TimeFormatting = TimeFormatting()) -> SummaryState {
        let highlights = updates.filter { $0.importance != .normal || bookmarks.contains($0.id) }.suffix(8).reversed()
        return SummaryState(window: window, app: app, duration: TimeFormatting.duration(duration), changes: updates.count,
                            important: updates.filter { $0.importance == .important }.count,
                            needsAction: updates.filter { $0.importance == .action }.count, saved: bookmarks.count,
                            highlights: highlights.map { ChangeItem($0, time: format.clock($0.at), bookmarked: bookmarks.contains($0.id)) })
    }
}
