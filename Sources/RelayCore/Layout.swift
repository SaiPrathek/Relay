import CoreGraphics
import Foundation

/// A piece of text found on screen. `rect` is normalised to the image (0–1) with a
/// top-left origin, the same convention as ScreenCaptureKit's dirty rects.
public struct TextBox: Codable, Equatable, Sendable {
    public var text: String
    public var rect: CGRect
    public var confidence: Float

    public init(text: String, rect: CGRect, confidence: Float = 1) {
        self.text = text
        self.rect = rect
        self.confidence = confidence
    }
}

/// Where one key fact sits on screen, so it can be re-read with text recognition
/// in a fraction of a second instead of asking the vision model again.
public struct FieldSlot: Codable, Equatable, Sendable {
    public var label: String
    /// The value's text when the slot was learned.
    public var value: String
    /// Where that text was found.
    public var box: CGRect
    /// The area searched on later reads: the box widened up to its neighbours, so a
    /// longer value ("Delayed" → "Final call") still falls inside.
    public var slot: CGRect
    /// Text that shared the value's line of text but is not part of it, such as the
    /// "Your alert: " in "Your alert: above $185.00".
    public var prefix: String
    public var suffix: String
    /// The widest gap between the words of the value when learned; wider gaps on a
    /// later read mean a neighbouring column has slid into the slot.
    public var maxGap: CGFloat = 0
    /// Other text on the value's line (a row's key such as "18:40 RA 218", or a "Status"
    /// label), for a value that fills its own box and so has no prefix; other fields'
    /// values are left out, since they change. If a later read finds none of it on the
    /// same line, the page has moved and the line is another row.
    public var neighbours: [String] = []
}

/// The fields of the watched window, located on screen. Learned from each vision
/// model reading and used between readings to follow changes quickly.
public struct Layout: Equatable, Sendable {
    public private(set) var slots: [String: FieldSlot] = [:]

    public init() {}

    public var isEmpty: Bool { slots.isEmpty }
    /// The areas worth re-reading when they change.
    public var regions: [CGRect] { slots.values.map(\.slot) }

    /// Locates each field's value among the recognised text. Fields that cannot be
    /// found unambiguously are left out and are only updated by the vision model.
    /// `hints` gives, per field key, where the model said the value is (the screen line
    /// it named); the value is looked for there first.
    public static func learn(fields: [StatusField], text: [TextBox], previous: Layout = Layout(),
                             hints: [String: CGRect] = [:]) -> Layout {
        var layout = Layout()
        let lines = Self.lines(text)
        for field in fields {
            let key = ChangeDetector.key(field.label)
            let near = previous.slots[key]?.box
            var found: FieldSlot?
            if let hint = hints[key] {
                let hinted = lines.filter { line in line.contains { abs($0.rect.midY - hint.midY) < hint.height * 0.6 } }
                found = locate(field, lines: hinted, all: text, near: near ?? hint)
            }
            if let slot = found ?? locate(field, lines: lines, all: text, near: near) {
                layout.slots[ChangeDetector.key(field.label)] = slot
            }
        }
        // Other fields' values change, so they cannot anchor a row.
        let values = Set(fields.map { normalize($0.value) })
        for key in layout.slots.keys { layout.slots[key]?.neighbours.removeAll { values.contains($0) } }
        return layout
    }

    /// Reads each located field from freshly recognised text. A nil value means the
    /// field could not be read this time; the caller should ask the vision model.
    public func read(_ text: [TextBox], minConfidence: Float = 0.4) -> [String: String?] {
        var values: [String: String?] = [:]
        for (key, slot) in slots {
            let inside = text
                .filter { slot.slot.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
                .sorted { $0.rect.minX < $1.rect.minX }
            guard let group = Self.group(inside, around: slot),
                  group.allSatisfy({ $0.confidence >= minConfidence }) else {
                values[key] = .some(nil)
                continue
            }
            var raw = group.map(\.text).joined(separator: " ")
            // The text around the value is its anchor: if it is gone, the line under
            // the slot is a different line (the page scrolled), not a new value.
            let p = slot.prefix.trimmingCharacters(in: .whitespaces)
            if !p.isEmpty, !raw.lowercased().hasPrefix(p.lowercased()) {
                values[key] = .some(nil)
                continue
            }
            if !slot.neighbours.isEmpty, let first = group.first {
                let line = text.filter { abs($0.rect.midY - first.rect.midY) <= first.rect.height * 0.5 }
                if !line.contains(where: { slot.neighbours.contains(Self.normalize($0.text)) }) {
                    values[key] = .some(nil)
                    continue
                }
            }
            raw = Self.strip(raw, prefix: slot.prefix, suffix: slot.suffix)
            values[key] = raw.isEmpty || !Self.sameShape(raw, as: slot.value) || !Self.plausible(raw, as: slot.value)
                ? .some(nil) : raw
        }
        return values
    }

    /// The text nearest where the value was, plus words next to it that are no
    /// further apart than the value's own words were.
    static func group(_ candidates: [TextBox], around slot: FieldSlot) -> [TextBox]? {
        let center = CGPoint(x: slot.box.midX, y: slot.box.midY)
        guard let nearest = candidates.min(by: {
            hypot($0.rect.midX - center.x, $0.rect.midY - center.y) < hypot($1.rect.midX - center.x, $1.rect.midY - center.y)
        }) else { return nil }
        // Only words on the same line as the nearest one; the slot's padding can reach
        // the lines above and below.
        let boxes = candidates.filter { abs($0.rect.midY - nearest.rect.midY) <= nearest.rect.height * 0.5 }
            .sorted { $0.rect.minX < $1.rect.minX }
        guard let seed = boxes.firstIndex(of: nearest) else { return nil }
        let allowed = max(slot.maxGap * 1.5 + 0.005, slot.box.height * 0.8)
        var low = seed, high = seed
        let overlap = -slot.box.height * 0.25
        func joins(_ gap: CGFloat) -> Bool { gap <= allowed && gap >= overlap }
        while low > 0, joins(boxes[low].rect.minX - boxes[low - 1].rect.maxX) { low -= 1 }
        while high < boxes.count - 1, joins(boxes[high + 1].rect.minX - boxes[high].rect.maxX) { high += 1 }
        return Array(boxes[low...high])
    }

    // MARK: Learning

    static func locate(_ field: StatusField, lines: [[TextBox]], all: [TextBox], near previous: CGRect? = nil) -> FieldSlot? {
        let wanted = normalize(field.value)
        guard !wanted.isEmpty else { return nil }
        struct Candidate { var run: [TextBox]; var line: [TextBox]; var range: Range<Int>; var exact: Bool; var joined: String }
        var candidates: [Candidate] = []
        for line in lines {
            for start in line.indices {
                for end in start..<min(start + 4, line.count) {
                    let run = Array(line[start...end])
                    let joined = run.map(\.text).joined(separator: " ")
                    let n = normalize(joined)
                    if n == wanted {
                        candidates.append(Candidate(run: run, line: line, range: start..<end + 1, exact: true, joined: joined))
                    } else if start == end, n.contains(wanted) {
                        candidates.append(Candidate(run: run, line: line, range: start..<end + 1, exact: false, joined: joined))
                    }
                    if n.count > wanted.count + 40 { break }
                }
            }
        }
        let exact = candidates.filter(\.exact)
        let pool = exact.isEmpty ? candidates : exact
        guard !pool.isEmpty else { return nil }
        // Short values ("0-0", "12'") easily match something else on the page, so they
        // are only trusted next to their label or as the most prominent match.
        let short = wanted.count <= 2 || (wanted.count <= 3 && wanted.allSatisfy { $0.isNumber || $0 == "." })
        let label = normalize(field.label)
        let anchors = label.isEmpty ? [] : all.filter { normalize($0.text).contains(label) }
        let nearest = pool.min { distance($0.run, anchors) < distance($1.run, anchors) }!
        let chosen: Candidate
        let closest = previous.map { p in pool.min { distance($0.run, p) < distance($1.run, p) }! }
        if let closest, let previous, distance(closest.run, previous) < 0.1 {
            // The value is where it was: the same field, even if it also appears elsewhere.
            chosen = closest
        } else if pool.count == 1, !short {
            chosen = pool[0]
        } else if distance(nearest.run, anchors) < 0.15 {
            chosen = nearest
        } else if short {
            let heights = all.map(\.rect.height).sorted()
            let median = heights.isEmpty ? 0 : heights[heights.count / 2]
            let prominent = pool.filter { $0.run.map(\.rect.height).max()! >= median * 1.3 }
            guard prominent.count == 1 else { return nil }
            chosen = prominent[0]
        } else {
            // Two matches: in a log or transcript the newest (lowest) is the live one.
            guard pool.count <= 2 else { return nil }
            chosen = pool.max { $0.run[0].rect.midY < $1.run[0].rect.midY }!
        }
        let box = chosen.run.map(\.rect).reduce(chosen.run[0].rect) { $0.union($1) }
        let (prefix, suffix) = chosen.exact ? ("", "") : affixes(of: chosen.joined, around: field.value)
        let gaps = zip(chosen.run, chosen.run.dropFirst()).map { $1.rect.minX - $0.rect.maxX }
        // A value alone in its box is anchored to the other text on its line instead.
        var neighbours: [String] = []
        if prefix.trimmingCharacters(in: .whitespaces).isEmpty {
            neighbours = chosen.line.indices.filter { !chosen.range.contains($0) }.map { normalize(chosen.line[$0].text) }
                .filter { $0.count >= 2 }
        }
        return FieldSlot(label: field.label, value: field.value, box: box,
                         slot: slot(for: box, range: chosen.range, line: chosen.line),
                         prefix: prefix, suffix: suffix, maxGap: max(0, gaps.max() ?? 0), neighbours: neighbours)
    }

    /// Widens the value's box sideways up to its neighbours on the same line, and a
    /// little vertically, so a changed value of a different length is still found.
    static func slot(for box: CGRect, range: Range<Int>, line: [TextBox]) -> CGRect {
        let reach = max(box.width, 0.08)
        let gap = 0.004
        var minX = max(0, box.minX - reach), maxX = min(1, box.maxX + reach)
        if range.lowerBound > 0 { minX = max(minX, line[range.lowerBound - 1].rect.maxX + gap) }
        if range.upperBound < line.count { maxX = min(maxX, line[range.upperBound].rect.minX - gap) }
        let pad = box.height * 0.35
        return CGRect(x: minX, y: max(0, box.minY - pad), width: max(maxX - minX, box.width), height: box.height + pad * 2)
    }

    static func distance(_ run: [TextBox], _ box: CGRect) -> Double {
        hypot(run[0].rect.midX - box.midX, run[0].rect.midY - box.midY)
    }

    static func distance(_ run: [TextBox], _ anchors: [TextBox]) -> Double {
        let c = CGPoint(x: run[0].rect.midX, y: run[0].rect.midY)
        return anchors.map { hypot($0.rect.midX - c.x, $0.rect.midY - c.y) }.min() ?? .infinity
    }

    /// Groups text into lines: boxes that overlap vertically by at least half their height.
    static func lines(_ text: [TextBox]) -> [[TextBox]] {
        var lines: [[TextBox]] = []
        for box in text.sorted(by: { $0.rect.midY < $1.rect.midY }) {
            // Compared with the line's first box, not its growing extent, so tightly
            // spaced lines (a terminal) do not snowball into one.
            if let i = lines.lastIndex(where: { line in
                let first = line[0].rect
                let overlap = min(first.maxY, box.rect.maxY) - max(first.minY, box.rect.minY)
                return overlap >= 0.5 * min(first.height, box.rect.height)
            }) {
                lines[i].append(box)
            } else {
                lines.append([box])
            }
        }
        return lines.map { $0.sorted { $0.rect.minX < $1.rect.minX } }
    }

    // MARK: Text helpers

    /// A number-like value (a score, price, gate or time) must still look like one
    /// with the same number of digit groups; anything else is treated as a misread
    /// and left to the vision model. Word values may change freely.
    static func sameShape(_ value: String, as learned: String) -> Bool {
        func groups(_ s: String) -> Int {
            s.split(whereSeparator: { !$0.isNumber }).count
        }
        func numeric(_ s: String) -> Bool {
            let alnum = s.filter { $0.isLetter || $0.isNumber }
            return !alnum.isEmpty && alnum.filter(\.isNumber).count * 2 >= alnum.count
        }
        guard numeric(learned) else { return true }
        return numeric(value) && groups(value) == groups(learned)
    }

    /// A word value may change freely, but not into something several times longer or
    /// shorter, which means another line or column was read.
    static func plausible(_ value: String, as learned: String) -> Bool {
        let a = max(1, normalize(value).count), b = max(1, normalize(learned).count)
        guard max(a, b) >= 6 else { return true }
        return Double(max(a, b)) / Double(min(a, b)) <= 3.5
    }

    /// Removes a field whose slot keeps failing, so it stops being re-read.
    public mutating func remove(_ key: String) { slots[key] = nil }

    /// Ignores case, spacing and punctuation, so "1 -0" matches "1 — 0".
    public static func normalize(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." })
    }

    /// The raw text before and after `value` inside `text`, matching as `normalize` does.
    static func affixes(of text: String, around value: String) -> (String, String) {
        let chars = Array(text)
        var kept: [Int] = []  // index into chars for each normalised character
        var normalized = ""
        for (i, ch) in chars.enumerated() {
            let n = normalize(String(ch))
            if !n.isEmpty { normalized += n; kept.append(contentsOf: Array(repeating: i, count: n.count)) }
        }
        let wanted = normalize(value)
        guard let r = normalized.range(of: wanted) else { return ("", "") }
        let start = normalized.distance(from: normalized.startIndex, to: r.lowerBound)
        let end = normalized.distance(from: normalized.startIndex, to: r.upperBound) - 1
        let prefix = String(chars[..<kept[start]])
        let suffix = String(chars[(kept[end] + 1)...])
        return (prefix, suffix)
    }

    static func strip(_ text: String, prefix: String, suffix: String) -> String {
        var t = text.trimmingCharacters(in: .whitespaces)
        let p = prefix.trimmingCharacters(in: .whitespaces), s = suffix.trimmingCharacters(in: .whitespaces)
        if !p.isEmpty, t.lowercased().hasPrefix(p.lowercased()) { t = String(t.dropFirst(p.count)) }
        if !s.isEmpty, t.lowercased().hasSuffix(s.lowercased()) { t = String(t.dropLast(s.count)) }
        return t.trimmingCharacters(in: .whitespaces)
    }
}
