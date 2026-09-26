import Foundation

/// A lossless record of the text on screen.
///
/// Every changed frame is read with text recognition and the lines that appeared or
/// disappeared are logged, so something shown only briefly is captured even while the
/// vision model is busy. The model later receives everything that appeared since its
/// previous reading, and lines that clearly matter (a failure, a warning, a finished
/// task) become updates at once.
public struct ScreenTextLog: Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var at: Date
        public var added: [String]
        public var removed: [String]
        /// Frames that could not be read before this one because the queue was full.
        public var skipped: Int
        /// The text already on screen when recording started.
        public var isBaseline = false

        public init(at: Date, added: [String], removed: [String], skipped: Int = 0) {
            self.at = at
            self.added = added
            self.removed = removed
            self.skipped = skipped
        }
    }

    /// Lines currently on screen, keyed by their normalised form.
    public private(set) var visible: [String: String] = [:]
    /// Entries not yet given to the vision model, oldest first.
    public private(set) var unread: [Entry] = []
    /// Lines already reported as updates, so a line scrolling back into view or read
    /// slightly differently is not reported twice.
    private var announced: [(key: String, at: Date)] = []
    /// The first reading is what was already on screen, which is not a change.
    private var hasBaseline = false

    public init() {}

    /// Takes one text reading of a frame. Returns the entry to log, or nil when the
    /// text did not change.
    public mutating func ingest(_ boxes: [TextBox], at date: Date, skipped: Int = 0) -> Entry? {
        var now: [String: String] = [:]
        for box in boxes {
            let text = box.text.trimmingCharacters(in: .whitespaces)
            let key = Self.key(text)
            if key.count >= 2, now[key] == nil { now[key] = text }
        }
        // Keep reading order (top to bottom) for added lines.
        let added = boxes.map { $0.text.trimmingCharacters(in: .whitespaces) }
            .filter { let k = Self.key($0); return k.count >= 2 && visible[k] == nil }
        let removed = visible.filter { now[$0.key] == nil }.map(\.value).sorted()
        visible = now
        var seen = Set<String>()
        let uniqueAdded = added.filter { seen.insert(Self.key($0)).inserted }
        guard !uniqueAdded.isEmpty || !removed.isEmpty || skipped > 0 else { return nil }
        var entry = Entry(at: date, added: uniqueAdded, removed: removed, skipped: skipped)
        entry.isBaseline = !hasBaseline
        hasBaseline = true
        unread.append(entry)
        // Bounded, in case the model is unavailable for a long time. The session file keeps everything.
        if unread.count > 500 { unread.removeFirst(unread.count - 500) }
        return entry
    }

    /// New lines in `entry` that deserve an update now: rated important or action, and
    /// not already reported.
    public mutating func updates(for entry: Entry) -> [RelayUpdate] {
        guard !entry.isBaseline else { return [] }
        return entry.added.compactMap { line in
            let level = ChangeDetector.importance(label: "", value: line)
            guard level != .normal else { return nil }
            // Letters only: timestamps and counts are often misread ("15:48:10]" as "15:48:101").
            let key = line.lowercased().filter(\.isLetter)
            announced.removeAll { entry.at.timeIntervalSince($0.at) > Self.repeatAfter }
            if announced.contains(where: { $0.key == key || (min($0.key.count, key.count) >= 8
                    && ($0.key.contains(key) || key.contains($0.key))) }) {
                return nil
            }
            announced.append((key, entry.at))
            return RelayUpdate(at: entry.at, title: line, detail: "Appeared on screen", importance: level)
        }
    }

    /// The same line is reported again only after this long, e.g. a second failure.
    public static let repeatAfter: TimeInterval = 120

    /// Lines that appeared since the previous model reading, oldest first, for the
    /// model's prompt. Important lines are kept first when there are more than `limit`.
    public func unreadLines(limit: Int = 40) -> [(at: Date, line: String)] {
        var lines: [(at: Date, line: String)] = []
        for entry in unread { for line in entry.added { lines.append((entry.at, line)) } }
        guard lines.count > limit else { return lines }
        let rated = lines.enumerated().map { (i: $0.offset, rank: ChangeDetector.importance(label: "", value: $0.element.line).rank) }
        let keep = Set(rated.sorted { $0.rank != $1.rank ? $0.rank > $1.rank : $0.i > $1.i }.prefix(limit).map(\.i))
        return lines.enumerated().filter { keep.contains($0.offset) }.map(\.element)
    }

    /// Called after a model reading succeeds; lines that appeared later stay unread.
    public mutating func markRead(through date: Date) {
        unread.removeAll { $0.at <= date }
    }

    public mutating func reset() {
        visible.removeAll()
        unread.removeAll()
        announced.removeAll()
        hasBaseline = false
    }

    static func key(_ line: String) -> String {
        line.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
