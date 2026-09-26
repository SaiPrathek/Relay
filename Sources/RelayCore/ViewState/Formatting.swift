import Foundation

/// Time strings for the view states, with an explicit time zone so renders and
/// tests are deterministic.
public struct TimeFormatting: Sendable {
    public var timeZone: TimeZone
    public var locale: Locale

    public init(timeZone: TimeZone = .current, locale: Locale = .current) {
        self.timeZone = timeZone
        self.locale = locale
    }

    public func clock(_ date: Date, seconds: Bool = true) -> String {
        Self.formatter(timeZone: timeZone, locale: locale, seconds: seconds).string(from: date)
    }

    /// Formatters are expensive to create and the away view formats every row every
    /// second, so they are cached per time zone, locale and format.
    nonisolated(unsafe) private static var cache: [String: DateFormatter] = [:]
    private static let lock = NSLock()

    static func formatter(timeZone: TimeZone, locale: Locale, seconds: Bool) -> DateFormatter {
        let key = "\(timeZone.identifier)|\(locale.identifier)|\(seconds)"
        lock.lock()
        defer { lock.unlock() }
        if let f = cache[key] { return f }
        let f = DateFormatter()
        f.timeZone = timeZone
        f.locale = locale
        f.dateFormat = seconds ? "HH:mm:ss" : "HH:mm"
        cache[key] = f
        return f
    }

    public static func ago(_ date: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        return s < 5 ? "just now" : s < 120 ? "\(s) s ago" : s < 7200 ? "\(s / 60) min ago" : "\(s / 3600) h ago"
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? "\(s / 3600) h \(s % 3600 / 60) min" : s >= 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s"
    }
}

extension Importance {
    /// Text that names the level, so it never depends on colour alone.
    public var label: String {
        switch self {
        case .normal: "Update"
        case .important: "Important"
        case .action: "Needs action"
        }
    }
}

/// One change as a row in a list.
public struct ChangeItem: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var detail: String
    public var importance: Importance
    public var time: String
    public var bookmarked: Bool
    /// Not yet seen: arrived since the user stepped away (or in the last few seconds).
    public var isNew: Bool
    /// Recovered from the thirty seconds before tracking started.
    public var recovered: Bool

    public init(_ update: RelayUpdate, time: String, bookmarked: Bool, isNew: Bool = false) {
        id = update.id
        title = update.title
        detail = update.detail
        importance = update.importance
        self.time = time
        self.bookmarked = bookmarked
        self.isNew = isNew
        recovered = update.beforeTracking == true
    }

    /// What a screen reader says for the row.
    public var spoken: String {
        [importance.label, title, detail, time, recovered ? "before tracking started" : "", bookmarked ? "saved" : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
