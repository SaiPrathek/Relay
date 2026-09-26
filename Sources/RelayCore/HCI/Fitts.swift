import CoreGraphics
import Foundation

/// Fitts' law (Shannon formulation, MacKenzie 1992): ID = log2(D/W + 1) bits, and
/// movement time MT = a + ID / TP.
public enum Fitts {
    /// Typical mouse throughput, bits per second (assumed; calibrate in the pilot).
    public static let throughput = 4.5
    public static let a = 0.1

    public static func indexOfDifficulty(distance: Double, width: Double) -> Double {
        log2(distance / max(width, 1) + 1)
    }

    public static func movementTime(id: Double) -> Double { a + id / throughput }

    public struct Row: Equatable, Sendable {
        public var screen: String
        public var target: String
        public var from: String
        public var distance: Double
        public var width: Double
        public var id: Double
        public var time: Double
        /// Smaller than the minimum pointer target.
        public var tooSmall: Bool
    }

    /// Measures moving from the centre of `from` to `target`. Width is the smaller
    /// side of the target, a conservative choice for two-dimensional targets.
    public static func row(screen: String, target: (String, CGRect), from: (String, CGRect), minimum: Double = 28) -> Row {
        let dx = target.1.midX - from.1.midX, dy = target.1.midY - from.1.midY
        let d = (dx * dx + dy * dy).squareRoot()
        let w = min(target.1.width, target.1.height)
        let id = indexOfDifficulty(distance: d, width: w)
        return Row(screen: screen, target: target.0, from: from.0, distance: d, width: w, id: id,
                   time: movementTime(id: id), tooSmall: w < minimum)
    }
}
