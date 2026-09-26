import Foundation

/// The Model Human Processor (Card, Moran & Newell, 1983): cycle times of the
/// perceptual, cognitive and motor processors, with their ranges, in milliseconds.
public enum MHP {
    public struct Cycle: Equatable, Sendable {
        public var typical: Double
        public var low: Double
        public var high: Double
    }

    public static let perceptual = Cycle(typical: 100, low: 50, high: 200)
    public static let cognitive = Cycle(typical: 70, low: 25, high: 170)
    public static let motor = Cycle(typical: 70, low: 30, high: 100)
    /// One eye fixation, including the saccade (typical 230 ms, 70–700).
    public static let fixation = Cycle(typical: 230, low: 70, high: 700)

    /// Simple reaction time: perceive, decide, act (typically 240 ms).
    public static var simpleReaction: Cycle {
        Cycle(typical: perceptual.typical + cognitive.typical + motor.typical,
              low: perceptual.low + cognitive.low + motor.low,
              high: perceptual.high + cognitive.high + motor.high)
    }

    /// Predicted time to see and take in the away view's main change on returning:
    /// one fixation to find it, one per `words` to read it, then a recognise cycle.
    /// A large, isolated hero needs no search, which is the point of the layout.
    public static func glanceRead(words: Int, searchFixations: Int = 1) -> Double {
        Double(searchFixations + max(1, words)) * fixation.typical + perceptual.typical + cognitive.typical
    }

    /// Changes closer together than one perceptual cycle are seen as one event
    /// (Bloch's law / perceptual fusion), so the view shows them as one.
    public static func fuse(_ times: [Date]) -> [[Date]] {
        var groups: [[Date]] = []
        for time in times.sorted() {
            if let last = groups.last?.last, time.timeIntervalSince(last) * 1000 < perceptual.typical {
                groups[groups.count - 1].append(time)
            } else {
                groups.append([time])
            }
        }
        return groups
    }
}
