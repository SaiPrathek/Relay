import CoreGraphics
import Foundation

/// A lossless record of the text on screen.
///
/// Every changed frame is read with text recognition and the lines that appeared or
/// disappeared are logged, so something shown only briefly is captured even while the
/// vision model is busy. The model later receives everything that appeared since its
/// previous reading, and lines that clearly matter (a failure, a warning, a finished
/// task) become updates at once.
///
/// Counters that only tick ("12s • 74 tokens" → "13s • 101 tokens") are logged as
/// ticks, not additions, so they neither wake the model nor crowd out real content.
public struct ScreenTextLog: Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var at: Date
        public var added: [String]
        public var removed: [String]
        /// Lines that changed in place by a tick or a misread character (their new text).
        public var ticked: [String]
        /// Frames that could not be read before this one because the queue was full.
        public var skipped: Int
        /// Text already on screen when recording started, or before the first model reading.
        public var isBaseline = false
        /// Where each added line is (same order as `added`); not saved.
        public var addedRects: [CGRect] = []

        public init(at: Date, added: [String], removed: [String], ticked: [String] = [], skipped: Int = 0) {
            self.at = at
            self.added = added
            self.removed = removed
            self.ticked = ticked
            self.skipped = skipped
        }

        enum CodingKeys: String, CodingKey { case at, added, removed, ticked, skipped, isBaseline }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            at = try c.decode(Date.self, forKey: .at)
            added = try c.decodeIfPresent([String].self, forKey: .added) ?? []
            removed = try c.decodeIfPresent([String].self, forKey: .removed) ?? []
            ticked = try c.decodeIfPresent([String].self, forKey: .ticked) ?? []
            skipped = try c.decodeIfPresent(Int.self, forKey: .skipped) ?? 0
            isBaseline = try c.decodeIfPresent(Bool.self, forKey: .isBaseline) ?? false
        }
    }

    /// One line on screen.
    public struct Line: Equatable, Sendable {
        public var text: String
        public var rect: CGRect
    }

    /// Lines currently on screen, by normalised text (a line can appear more than once).
    public private(set) var visible: [String: [Line]] = [:]
    /// Lines missing from the latest readings, and for how many readings in a row.
    private var missing: [String: Int] = [:]
    /// Entries not yet given to the vision model, oldest first.
    public private(set) var unread: [Entry] = []
    /// Lines already reported as updates, so a line scrolling back into view or read
    /// slightly differently is not reported twice within `repeatAfter`.
    private var announced: [(key: String, at: Date)] = []
    /// Places where a line changed only in its numbers, and when. A second such change in
    /// the same place within `tickWindow` marks a ticking counter.
    private var numberChanges: [(rect: CGRect, at: Date)] = []
    public static let tickWindow: TimeInterval = 30
    /// Until the first model reading, what is on screen counts as the starting state.
    public private(set) var baselineOpen = true
    /// First words of the important facts' values ("phase" for "PHASE 2/5 Building"). A
    /// new line that starts the same way is the next value of that fact, reported at once
    /// instead of waiting for the model (a log that prints each phase on a new line).
    public var anchors: Set<String> = []
    /// Where the followed item's facts are (the learned field slots). A lone status word
    /// ("Boarding") is urgent only there: elsewhere it is likely another row of a table.
    public var focusRegions: [CGRect] = []
    /// The last entry had an urgent word held back because it was outside the followed
    /// item's place; the model should look at once rather than at its usual pace.
    public private(set) var heldBack = false

    /// The same line is reported again only after this long, e.g. a second failure.
    public static let repeatAfter: TimeInterval = 120
    /// Readings a line must be missing for before it counts as removed; text
    /// recognition sometimes drops a line for one frame.
    public static let removeAfter = 2

    public init() {}

    /// Text of the lines on screen, for suggestions.
    public var visibleText: [String] { visible.values.flatMap { $0.map(\.text) } }

    /// Ends the starting state: from now on new lines are changes.
    public mutating func closeBaseline() { baselineOpen = false }

    /// Takes one text reading of a frame. Returns the entry to log, or nil when the
    /// text did not change.
    public mutating func ingest(_ boxes: [TextBox], at date: Date, skipped: Int = 0) -> Entry? {
        var now: [String: [Line]] = [:]
        for line in Self.lines(boxes) where Self.key(line.text).count >= 2 {
            now[Self.key(line.text), default: []].append(line)
        }
        // Additions: new lines, or more copies of a line than before.
        var added: [Line] = []
        for (key, lines) in now {
            let had = visible[key]?.count ?? 0
            if lines.count > had { added += lines.suffix(lines.count - had) }
        }
        // Removals only after a line has been missing for `removeAfter` readings.
        var removed: [Line] = []
        var kept = now
        for (key, lines) in visible where (now[key]?.count ?? 0) < lines.count {
            let misses = (missing[key] ?? 0) + 1
            if misses >= Self.removeAfter {
                removed += lines.suffix(lines.count - (now[key]?.count ?? 0))
                missing[key] = nil
            } else {
                missing[key] = misses
                kept[key] = lines
            }
        }
        for key in now.keys where (now[key]?.count ?? 0) >= (visible[key]?.count ?? 0) { missing[key] = nil }
        // A line that replaced another in the same place changed in place. It is a tick
        // (logged, but no news) when it is a misread letter, or when its numbers changed
        // and the same place already changed that way recently: a timer or counter. A
        // one-off number change (a gate, a score) is still news.
        numberChanges.removeAll { date.timeIntervalSince($0.at) > Self.tickWindow }
        var ticked: [String] = []
        func isTick(_ old: Line, _ line: Line) -> Bool {
            guard Self.samePlace(old.rect, line.rect) else { return false }
            if TextSimilarity.misread(old.text, line.text) { return true }
            // An urgent line is never a tick, even if only its numbers changed.
            guard TextSimilarity.digitsOnlyChange(old.text, line.text), ChangeDetector.lineImportance(line.text) == .normal
            else { return false }
            let seen = numberChanges.contains { Self.samePlace($0.rect, line.rect) }
            numberChanges.append((line.rect, date))
            return seen
        }
        added.removeAll { line in
            if let i = removed.firstIndex(where: { isTick($0, line) }) {
                removed.remove(at: i)
                ticked.append(line.text)
                return true
            }
            if let old = kept.first(where: { key, lines in missing[key] != nil && lines.contains { isTick($0, line) } }) {
                kept[old.key] = nil
                missing[old.key] = nil
                ticked.append(line.text)
                return true
            }
            return false
        }
        visible = kept
        guard !added.isEmpty || !removed.isEmpty || !ticked.isEmpty || skipped > 0 else { return nil }
        added.sort { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
        var entry = Entry(at: date, added: added.map(\.text), removed: removed.map(\.text).sorted(), ticked: ticked, skipped: skipped)
        entry.isBaseline = baselineOpen
        entry.addedRects = added.map(\.rect)
        if !entry.added.isEmpty {
            unread.append(Entry(at: date, added: entry.added, removed: []))
            // Bounded, in case the model is unavailable for a long time. The session file keeps everything.
            if unread.count > 500 { unread.removeFirst(unread.count - 500) }
        }
        return entry
    }

    /// The update to raise now for an entry's urgent lines (important or action, not
    /// already reported), merged into one; empty when there is none.
    public mutating func updates(for entry: Entry) -> [RelayUpdate] {
        guard !entry.isBaseline else { return [] }
        // A line with its own timestamp is one event for the whole session; others may
        // be reported again after `repeatAfter` (a second failure of the same test).
        announced.removeAll { !$0.key.hasPrefix("@") && entry.at.timeIntervalSince($0.at) > Self.repeatAfter }
        var urgent: [(line: String, level: Importance)] = []
        heldBack = false
        for (i, line) in entry.added.enumerated() {
            var level = ChangeDetector.lineImportance(line)
            if level == .normal, Self.anchor(line).map(anchors.contains) == true { level = .important }
            guard level != .normal else { continue }
            // One or two words with no context: urgent only in the followed item's place.
            let words = TextSimilarity.strippingTimestamp(line).split(whereSeparator: \.isWhitespace).count
            if words <= 2, i < entry.addedRects.count {
                let rect = entry.addedRects[i]
                guard focusRegions.contains(where: { $0.insetBy(dx: -0.01, dy: -0.01).intersects(rect) }) else {
                    heldBack = true
                    continue
                }
            }
            // Compared without the timestamp and tolerating a misread character, but
            // keeping digits, so "Test 3 failed" and "Test 7 failed" are both reported.
            let key = Self.announceKey(line)
            if isAnnounced(key, at: entry.at) { continue }
            announced.append((key, entry.at))
            urgent.append((line, level))
        }
        guard let lead = urgent.max(by: { $0.level.rank < $1.level.rank }) else { return [] }
        let others = urgent.filter { $0.line != lead.line }.map { TextSimilarity.strippingTimestamp($0.line) }
        let detail = others.isEmpty ? "Appeared on screen" : "Also: " + others.joined(separator: " · ")
        return [RelayUpdate(at: entry.at, title: TextSimilarity.strippingTimestamp(lead.line), detail: detail,
                            importance: lead.level)]
    }

    /// Registers a line reported some other way (a model's event). Returns false when it
    /// was already reported, so the same failure is not announced twice.
    public mutating func announce(_ line: String, at date: Date) -> Bool {
        let key = Self.announceKey(line)
        announced.removeAll { !$0.key.hasPrefix("@") && date.timeIntervalSince($0.at) > Self.repeatAfter }
        guard !isAnnounced(key, at: date) else { return false }
        announced.append((key, date))
        return true
    }

    /// Lines that appeared since the previous model reading, oldest first, for the
    /// model's prompt. Important lines are kept first when there are more than `limit`.
    public func unreadLines(limit: Int = 40) -> [(at: Date, line: String)] {
        var lines: [(at: Date, line: String)] = []
        for entry in unread { for line in entry.added { lines.append((entry.at, line)) } }
        guard lines.count > limit else { return lines }
        let rated = lines.enumerated().map { (i: $0.offset, rank: ChangeDetector.lineImportance($0.element.line).rank) }
        let keep = Set(rated.sorted { $0.rank != $1.rank ? $0.rank > $1.rank : $0.i > $1.i }.prefix(limit).map(\.i))
        return lines.enumerated().filter { keep.contains($0.offset) }.map(\.element)
    }

    /// Called after a model reading succeeds; lines that appeared later stay unread.
    public mutating func markRead(through date: Date) {
        unread.removeAll { $0.at <= date }
    }

    public mutating func reset() {
        self = ScreenTextLog()
    }

    /// The first word of a value, without a timestamp, when it can identify a fact: at
    /// least three letters, and followed by more text ("PHASE 2/5 …", "Gate B18").
    public static func anchor(_ value: String) -> String? {
        let words = TextSimilarity.strippingTimestamp(value).split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, let first = words.first else { return nil }
        let word = first.lowercased().filter(\.isLetter)
        guard word.count >= 3, word.count == first.filter(\.isLetter).count, !Self.commonWords.contains(word) else { return nil }
        return word
    }

    /// Drops the window's title bar: text in its top `band` (a fraction of the height)
    /// that repeats the window title ("user — RelaySim — sleep ◂ run.sh — 120×30"). The
    /// title is already known, and its process names and sizes are not facts (I-30).
    public static func withoutTitleBar(_ boxes: [TextBox], title: String, band: CGFloat) -> [TextBox] {
        let titleWords = Set(title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard !titleWords.isEmpty else { return boxes }
        return boxes.filter { box in
            guard box.rect.maxY <= band * 1.2 else { return true }
            let words = box.text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            guard !words.isEmpty else { return false }
            return Double(words.filter(titleWords.contains).count) / Double(words.count) < 0.5
        }
    }

    /// Anchors of a reading's important facts (by label: phase, status, gate…).
    public static func anchors(for snapshot: Snapshot) -> Set<String> {
        Set(snapshot.fields.filter { ChangeDetector.importance(label: $0.label, value: "") != .normal }.compactMap { anchor($0.value) })
    }

    static let commonWords: Set<String> = ["the", "and", "for", "with", "from", "this", "that", "your", "you", "are", "was", "not", "all"]

    // MARK: Lines

    static func key(_ line: String) -> String {
        line.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Timestamped lines keep their timestamp (marked "@") so the same event is
    /// recognised even when read again minutes later; others are compared without it.
    public static func announceKey(_ line: String) -> String {
        let bare = TextSimilarity.strippingTimestamp(line)
        return bare == line ? TextSimilarity.key(bare) : "@" + TextSimilarity.key(line)
    }

    /// Already reported. A line with a timestamp and the same text without one (a log
    /// line, and the model's copy of it as a field value) are the same when close in time.
    func isAnnounced(_ key: String, at date: Date) -> Bool {
        announced.contains { old in
            if old.key.hasPrefix("@") != key.hasPrefix("@") {
                guard date.timeIntervalSince(old.at) <= Self.repeatAfter else { return false }
                let (stamped, plain) = old.key.hasPrefix("@") ? (old.key, key) : (key, old.key)
                return Self.sameAnnouncement(String(stamped.dropFirst().drop { $0.isNumber }), plain)
            }
            return Self.sameAnnouncement(old.key, key)
        }
    }

    /// The same announcement: nearly identical (a misread character), or one is a
    /// truncated copy of the other (a wrapped or clipped re-read).
    public static func sameAnnouncement(_ a: String, _ b: String) -> Bool {
        // Timestamped lines: compare the clock time and the text separately.
        if a.hasPrefix("@"), b.hasPrefix("@") {
            func split(_ k: String) -> (time: String, rest: String) {
                let body = k.dropFirst()
                return (String(body.prefix { $0.isNumber }), String(body.drop { $0.isNumber }))
            }
            let x = split(a), y = split(b)
            // The same clock time, or (when one of them is not a valid time, like
            // "15:48:101") the same give or take one misread digit; and the same text.
            func valid(_ t: String) -> Bool {
                let d = t.compactMap(\.wholeNumberValue)
                guard d.count == 4 || d.count == 6 else { return false }
                return d[0] * 10 + d[1] < 24 && d[2] * 10 + d[3] < 60 && (d.count == 4 || d[4] * 10 + d[5] < 60)
            }
            let sameTime = valid(x.time) && valid(y.time) ? x.time == y.time : TextSimilarity.similarity(x.time, y.time) >= 0.8
            guard sameTime, x.rest.count >= 8 else { return false }
            return x.rest == y.rest || (min(x.rest.count, y.rest.count) >= 12 && (x.rest.hasPrefix(y.rest) || y.rest.hasPrefix(x.rest)))
        }
        if TextSimilarity.similarity(a, b) >= 0.95 { return true }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        return short.count >= 12 && long.hasPrefix(short)
    }

    static func samePlace(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.midY - b.midY) < max(a.height, b.height) * 0.6 && abs(a.minX - b.minX) < 0.03
    }

    /// Recognised text as lines in reading order, with wrapped lines joined: a line
    /// that reaches the right edge of its column continues on the next line when that
    /// line starts at the same left edge, directly below, without its own timestamp.
    public static func lines(_ boxes: [TextBox]) -> [Line] {
        let sorted = boxes.map { Line(text: $0.text.trimmingCharacters(in: .whitespaces), rect: $0.rect) }
            .filter { !$0.text.isEmpty }
            .sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
        var result: [Line] = []
        for line in sorted {
            if let last = result.last, continues(last, with: line, among: sorted) {
                result[result.count - 1] = Line(text: last.text + (last.text.hasSuffix("-") ? "" : " ") + line.text,
                                                rect: last.rect.union(line.rect))
            } else {
                result.append(line)
            }
        }
        return result
    }

    static func continues(_ a: Line, with b: Line, among all: [Line]) -> Bool {
        let height = max(a.rect.height, b.rect.height)
        let below = b.rect.minY - a.rect.maxY
        guard below >= -height * 0.3, below < height * 0.6, abs(b.rect.minX - a.rect.minX) < 0.01 else { return false }
        // `a` reaches (nearly) the right edge of the text in its column.
        let column = all.filter { abs($0.rect.minX - a.rect.minX) < 0.01 }
        let right = column.map(\.rect.maxX).max() ?? a.rect.maxX
        // …and `b`, the remainder, is shorter: two full-width lines are separate lines.
        guard a.rect.maxX >= right - 0.02, b.rect.maxX < right - 0.02, a.rect.width > 0.2, column.count >= 3 else { return false }
        if a.text.last.map({ ".!?:;".contains($0) }) ?? false { return false }
        return TextSimilarity.strippingTimestamp(b.text) == b.text
    }
}
