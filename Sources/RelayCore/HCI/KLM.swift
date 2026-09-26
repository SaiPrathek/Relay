import Foundation

/// The Keystroke-Level Model (Card, Moran & Newell, 1980): a task's expert,
/// error-free execution time as the sum of its operators.
public struct KLM: Equatable, Sendable {
    public enum Operator: Equatable, Sendable {
        /// Press a key or button.
        case k
        /// Point with the mouse.
        case p
        /// Press or release the mouse button (a click is two).
        case b
        /// Move the hand between keyboard and mouse.
        case h
        /// Mentally prepare.
        case m
        /// Wait for the system.
        case r(Double)
    }

    /// Keystroke times by typist (Card et al.): best 0.08 s, good 0.12, average skilled 0.20,
    /// average non-secretary 0.28.
    public var keystroke: Double
    public static let pointing = 1.1
    public static let button = 0.1
    public static let homing = 0.4
    public static let mental = 1.35

    public init(keystroke: Double = 0.20) { self.keystroke = keystroke }

    public func time(_ op: Operator) -> Double {
        switch op {
        case .k: keystroke
        case .p: Self.pointing
        case .b: Self.button
        case .h: Self.homing
        case .m: Self.mental
        case let .r(t): t
        }
    }

    public func time(_ ops: [Operator]) -> Double { ops.map(time).reduce(0, +) }

    /// Parses "M P B H M K[Flight RA 218] K R(0.5)". `B` is one press or release,
    /// `BB` a click, `K[text]` one keystroke per character, `R(t)` a wait.
    public static func parse(_ script: String) -> [Operator] {
        var ops: [Operator] = []
        var rest = Substring(script)
        while let c = rest.first {
            rest = rest.dropFirst()
            switch c {
            case "K":
                if rest.first == "[", let close = rest.firstIndex(of: "]") {
                    ops += Array(repeating: .k, count: rest[rest.index(after: rest.startIndex)..<close].count)
                    rest = rest[rest.index(after: close)...]
                } else {
                    ops.append(.k)
                }
            case "P": ops.append(.p)
            case "B": ops.append(.b)
            case "H": ops.append(.h)
            case "M": ops.append(.m)
            case "R":
                if rest.first == "(", let close = rest.firstIndex(of: ")"),
                   let t = Double(rest[rest.index(after: rest.startIndex)..<close]) {
                    ops.append(.r(t))
                    rest = rest[rest.index(after: close)...]
                }
            default: break
            }
        }
        return ops
    }

    /// Tasks compared in the report (klm.md). Starting with the hand on the mouse.
    public static let tasks: [(name: String, script: String)] = [
        ("Set focus: alert dialog (before)", "P BB M P BB H M K[Flight RA 218] K"),
        ("Set focus: inline field", "P BB H M K[Flight RA 218] K"),
        ("Set focus: inline field + suggestion", "P BB H M K[RA] M K K"),
        ("Step away: bar button", "M P BB"),
        ("Step away: hotkey ⌥⇧R", "H M KKK"),
        ("Step away: camera mode", ""),
        ("Return and find the failure: old view", "M P BB M M"),
        ("Return and find the failure: hero", "M P BB M"),
    ]
}
