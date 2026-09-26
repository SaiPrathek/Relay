import Foundation

/// Decides whether a new capture differs enough from the last one sent to Claude.
///
/// Frames are compared as small grayscale thumbnails, so identical screens cost
/// nothing. A periodic refresh still goes out so slow, subtle changes are not
/// missed forever.
public struct ChangeGate: Sendable {
    /// Mean absolute difference per pixel (0–255) that counts as a change.
    public var threshold: Double
    public var refreshInterval: TimeInterval
    private var lastSent: [UInt8]?
    private var lastSentAt: Date?

    public init(threshold: Double = 1.5, refreshInterval: TimeInterval = 120) {
        self.threshold = threshold
        self.refreshInterval = refreshInterval
    }

    /// Difference in one pixel that counts on its own, so a small badge or status dot
    /// changing colour is not averaged away over the whole window.
    public var pixelThreshold = 24

    public func shouldSend(_ thumbnail: [UInt8], now: Date) -> Bool {
        guard let lastSent, let lastSentAt, lastSent.count == thumbnail.count else { return true }
        if now.timeIntervalSince(lastSentAt) >= refreshInterval { return true }
        if Self.difference(lastSent, thumbnail) >= threshold { return true }
        return zip(lastSent, thumbnail).contains { abs(Int($0) - Int($1)) >= pixelThreshold }
    }

    public mutating func markSent(_ thumbnail: [UInt8], now: Date) {
        lastSent = thumbnail
        lastSentAt = now
    }

    public mutating func reset() {
        lastSent = nil
        lastSentAt = nil
    }

    public static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var total = 0
        for i in a.indices { total += abs(Int(a[i]) - Int(b[i])) }
        return Double(total) / Double(a.count)
    }
}
