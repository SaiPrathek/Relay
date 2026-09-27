import Foundation

/// Hick–Hyman law: choice time grows with the information in the choice,
/// T = a + b·H, where H = log2(n + 1) for n equally likely items, or
/// Σ pᵢ·log2(1/pᵢ + 1) when some items are chosen more often.
public enum HickHyman {
    /// Constants for menu selection (assumed; calibrate in the pilot).
    public static let a = 0.2
    public static let b = 0.15

    public static func bits(choices n: Int) -> Double { log2(Double(n) + 1) }

    public static func bits(probabilities: [Double]) -> Double {
        let total = probabilities.reduce(0, +)
        guard total > 0 else { return 0 }
        return probabilities.filter { $0 > 0 }.map { p in let q = p / total; return q * log2(1 / q + 1) }.reduce(0, +)
    }

    public static func time(bits: Double) -> Double { a + b * bits }
}

/// A menu described as data, so the bar renders it and the Hick–Hyman audit
/// measures exactly what users see.
public struct MenuSpec: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var symbol: String
        public var shortcut: String?
        public init(_ id: String, _ title: String, symbol: String, shortcut: String? = nil) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.shortcut = shortcut
        }
    }

    public var title: String
    /// Groups are separated by dividers (Gestalt proximity inside a menu).
    public var groups: [[Item]]
    public var items: [Item] { groups.flatMap { $0 } }

    public init(title: String, groups: [[Item]]) {
        self.title = title
        self.groups = groups
    }

    /// The Options menu. Focus moved to its own control on the bar, and the stray
    /// Quit button next to the grip moved here.
    public static let options = MenuSpec(title: "Options", groups: [
        [.init("history", "History and Saved Changes…", symbol: "clock", shortcut: "⌘Y"),
         .init("dashboards", "Open Demo Dashboards", symbol: "rectangle.3.group")],
        [.init("study", "Study Console…", symbol: "list.clipboard"),
         .init("settings", "Settings…", symbol: "gearshape", shortcut: "⌘,")],
        // A floating panel has no window buttons: hiding is the bar's close/minimise.
        [.init("hide", "Hide Toolbar", symbol: "eye.slash"),
         .init("quit", "Quit Relay", symbol: "power", shortcut: "⌘Q")],
    ])

    /// The Options menu before the overhaul (commit 23bbb26), for the audit.
    public static let optionsBefore = MenuSpec(title: "Options (before)", groups: [
        [.init("focus", "Set Focus…", symbol: ""), .init("history", "History and Saved Changes…", symbol: ""),
         .init("dashboards", "Open Demo Dashboards", symbol: "")],
        [.init("study", "Study Console…", symbol: ""), .init("settings", "Settings…", symbol: "")],
        [.init("quit", "Quit Relay", symbol: "")],
    ])
}
