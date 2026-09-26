import Foundation

/// Text size for reading at a glance from a distance, from visual angle.
///
/// A character of height h seen from distance d subtends θ = 2·atan(h / 2d), so
/// h = 2d·tan(θ/2). Legibility guidance puts comfortable reading at about 20–22
/// minutes of arc and the minimum at about 16. Cap height is taken as 0.7 of the
/// font size.
public struct GlanceSizing: Equatable, Sendable {
    public enum Distance: String, CaseIterable, Codable, Sendable {
        case desk, room
        public var metres: Double { self == .desk ? 0.6 : 2.0 }
        public var label: String { self == .desk ? "At the desk (60 cm)" : "Across the room (2 m)" }
    }

    public static let comfortableArcmin = 20.0
    public static let minimumArcmin = 16.0
    static let capHeightRatio = 0.7

    /// Viewing distance in metres.
    public var distance: Double
    /// Physical size of one point on this display, in millimetres (about 0.2 on a MacBook).
    public var millimetresPerPoint: Double

    public init(distance: Double, millimetresPerPoint: Double = 0.2) {
        self.distance = distance
        self.millimetresPerPoint = millimetresPerPoint
    }

    /// Character (cap) height in millimetres that subtends `arcmin`.
    public func capHeight(arcmin: Double) -> Double {
        let theta = arcmin / 60 * .pi / 180
        return 2 * distance * 1000 * tan(theta / 2)
    }

    /// Font size in points whose capitals subtend `arcmin`.
    public func pointSize(arcmin: Double) -> Double {
        capHeight(arcmin: arcmin) / Self.capHeightRatio / millimetresPerPoint
    }

    /// Body text: comfortable at this distance, never below 13 pt.
    public var body: Double { max(13, pointSize(arcmin: Self.comfortableArcmin)) }
    /// The main change: twice the comfortable angle, so it reads first (figure-ground).
    public var hero: Double { max(28, pointSize(arcmin: Self.comfortableArcmin * 2)) }
    /// Labels and times: the minimum legible angle.
    public var caption: Double { max(11, pointSize(arcmin: Self.minimumArcmin)) }
}
