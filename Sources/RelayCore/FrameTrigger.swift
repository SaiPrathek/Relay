import CoreGraphics
import Foundation

/// Decides when to read the watched window, from the change events the screen
/// stream reports.
///
/// Changes are collected until the window has been still for `settle` seconds (so a
/// half-drawn page is never read), or until `maxWait` if it never settles. A settled
/// change that touches a known field asks for a quick text read; a big change, or a
/// change elsewhere that is not background noise, asks for a vision model reading.
/// Areas that change on most events, such as clocks and tickers, are learned as
/// noise and ignored.
public struct FrameTrigger: Sendable {
    public struct Config: Equatable, Sendable {
        public var settle: TimeInterval = 0.4
        public var maxWait: TimeInterval = 3
        /// Share of the window that must change in a single frame to count as a new
        /// page (scroll, navigation). Judged per frame, so small changes that pile up
        /// during a long animation never add up to one.
        public var bigChange: Double = 0.4
        /// Least time between model readings caused by changes outside known fields.
        public var modelInterval: TimeInterval = 30
        /// A model reading at least this often, to catch anything the triggers missed.
        public var heartbeat: TimeInterval = 120
        public init() {}
    }

    public enum ModelReason: String, Sendable {
        /// Nothing has been read yet.
        case first
        /// The page changed substantially, so field positions are stale.
        case layout
        /// Something outside the known fields changed.
        case content
        /// Confirms a change found by text recognition, or one it could not read.
        case check
        case heartbeat
    }

    public struct Read: Equatable, Sendable {
        /// Re-read the known fields with text recognition.
        public var text: Bool
        /// Ask the vision model, for this reason.
        public var model: ModelReason?
    }

    public var config: Config
    public private(set) var regions: [CGRect] = []

    static let columns = 32, rows = 20
    private var noise = [Double](repeating: 0, count: columns * rows)
    private var burstStart: Date?
    private var lastChange: Date?
    private var dirty: [CGRect] = []
    private var resized = false
    private var burstFrames = 0
    private var burstMaxFrame = 0.0
    /// How the last settled change was judged, for diagnostics; `settled` counts them.
    public private(set) var lastSettle = ""
    public private(set) var lastSettleReason: ModelReason?
    public private(set) var settled = 0
    private var lastModelAt: Date?
    private var pendingModel: ModelReason?

    public init(config: Config = Config()) {
        self.config = config
    }

    public mutating func setRegions(_ regions: [CGRect]) {
        self.regions = regions
    }

    /// Records a frame whose pixels changed. `dirty` rects are normalised (0–1).
    public mutating func frameChanged(dirty rects: [CGRect], resized: Bool = false, now: Date) {
        guard resized || !rects.isEmpty else { return }
        if burstStart == nil { burstStart = now }
        lastChange = now
        dirty.append(contentsOf: rects)
        self.resized = self.resized || resized
        burstFrames += 1
        burstMaxFrame = max(burstMaxFrame, Self.coverage(rects))
    }

    /// Asks the model for a reading as soon as possible.
    public mutating func requestModel(_ reason: ModelReason) {
        pendingModel = Self.stronger(pendingModel, reason)
    }

    /// Claims a model reading. Returns the previous reading time, for `modelSkipped`.
    @discardableResult
    public mutating func modelStarted(now: Date) -> Date? {
        let previous = lastModelAt
        lastModelAt = now
        pendingModel = nil
        return previous
    }

    /// A claimed reading was not sent (the window looked the same), so it does not
    /// use up the rate limit.
    public mutating func modelSkipped(previous: Date?) {
        lastModelAt = previous
    }

    /// What to read now, if anything. Call on every frame and on a short timer.
    public mutating func poll(now: Date) -> Read? {
        var text = false
        if let start = burstStart, let last = lastChange,
           now.timeIntervalSince(last) >= config.settle || now.timeIntervalSince(start) >= config.maxWait {
            text = settleBurst()
        }
        if lastModelAt == nil, regions.isEmpty { pendingModel = Self.stronger(pendingModel, .first) }
        if let last = lastModelAt, now.timeIntervalSince(last) >= config.heartbeat {
            pendingModel = Self.stronger(pendingModel, .heartbeat)
        }
        var model: ModelReason?
        if let reason = pendingModel {
            let rested = lastModelAt.map { now.timeIntervalSince($0) >= config.modelInterval } ?? true
            if reason != .content || rested { model = reason }
        }
        return text || model != nil ? Read(text: text, model: model) : nil
    }

    public mutating func reset() {
        self = FrameTrigger(config: config)
    }

    /// Whether a settled change is waiting (for tests and diagnostics).
    public var isCollecting: Bool { burstStart != nil }

    private mutating func settleBurst() -> Bool {
        defer {
            burstStart = nil
            lastChange = nil
            dirty = []
            resized = false
            burstFrames = 0
            burstMaxFrame = 0
        }
        let touched = Self.cells(dirty)
        let coverage = Double(touched.count) / Double(Self.columns * Self.rows)
        let big = resized || burstMaxFrame >= config.bigChange
        lastSettle = String(format: "union %.0f%%, largest frame %.0f%%, %d frames over %.1f s%@",
                            coverage * 100, burstMaxFrame * 100, burstFrames,
                            (lastChange ?? .distantPast).timeIntervalSince(burstStart ?? .distantPast),
                            resized ? ", resized" : "")
        settled += 1
        lastSettleReason = nil
        let inRegions = Set(Self.cells(regions))
        let outside = touched.filter { !inRegions.contains($0) && noise[$0] < 0.5 }
        // Learn the background noise after deciding, so a first change always counts.
        for i in noise.indices { noise[i] = noise[i] * 0.8 + (touched.contains(i) ? 0.2 : 0) }
        if big {
            lastSettleReason = .layout
            pendingModel = Self.stronger(pendingModel, .layout)
            return false
        }
        if !outside.isEmpty {
            lastSettleReason = .content
            pendingModel = Self.stronger(pendingModel, .content)
        }
        return !regions.isEmpty && dirty.contains { d in regions.contains { $0.intersects(d) } }
    }

    public static func coverage(_ rects: [CGRect]) -> Double {
        Double(cells(rects).count) / Double(columns * rows)
    }

    static func cells(_ rects: [CGRect]) -> Set<Int> {
        var cells = Set<Int>()
        for r in rects {
            let r = r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !r.isNull else { continue }
            // A rect ending exactly on a cell boundary does not reach into the next cell.
            let x0 = min(columns - 1, Int(r.minX * Double(columns)))
            let x1 = min(columns - 1, max(x0, Int((r.maxX * Double(columns)).rounded(.up)) - 1))
            let y0 = min(rows - 1, Int(r.minY * Double(rows)))
            let y1 = min(rows - 1, max(y0, Int((r.maxY * Double(rows)).rounded(.up)) - 1))
            for y in y0...max(y0, y1) { for x in x0...max(x0, x1) { cells.insert(y * columns + x) } }
        }
        return cells
    }

    private static let order: [ModelReason] = [.heartbeat, .content, .check, .layout, .first]
    static func stronger(_ a: ModelReason?, _ b: ModelReason) -> ModelReason {
        guard let a else { return b }
        return order.firstIndex(of: a)! >= order.firstIndex(of: b)! ? a : b
    }
}
