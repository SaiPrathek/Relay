import CoreGraphics
import Foundation
import RelayCore
import RelayUI

/// The human-performance reports written next to the renders.
enum Reports {
    static func hick() -> String {
        var md = "# Hick–Hyman audit of the bar's menus\n\nT = a + b·H with a = \(HickHyman.a) s, b = \(HickHyman.b) s/bit (assumed constants; calibrate in the pilot). Equal probabilities: H = log2(n + 1).\n\n| Menu | Items | H (bits) | T (s) |\n|---|---|---|---|\n"
        let menus: [(String, Int)] = [
            (MenuSpec.optionsBefore.title, MenuSpec.optionsBefore.items.count),
            (MenuSpec.options.title, MenuSpec.options.items.count),
            ("Lookback", Lookback.presets.count),
            ("Switching mode", SwitchMode.allCases.count),
            ("Focus suggestions (at most)", 3),
        ]
        for (name, n) in menus {
            let h = HickHyman.bits(choices: n)
            md += "| \(name) | \(n) | \(fmt(h)) | \(fmt(HickHyman.time(bits: h))) |\n"
        }
        return md
    }

    static func klm() -> String {
        var md = "# Keystroke-Level Model estimates\n\nOperators (Card, Moran & Newell): K = 0.20 s (average skilled typist), P = 1.1, B = 0.1 (a click is BB), H = 0.4, M = 1.35. Hand starts on the mouse.\n\n| Task | Operators | Time (s) |\n|---|---|---|\n"
        let klm = KLM()
        for task in KLM.tasks {
            md += "| \(task.name) | `\(task.script.isEmpty ? "(none: leaving the desk is the action)" : task.script)` | \(fmt(klm.time(KLM.parse(task.script)))) |\n"
        }
        return md
    }

    /// Fitts' law for each tagged control, measured from the centre of the screen and,
    /// where it matters, from where the eye and pointer already are.
    static func fitts(_ frames: [String: [TargetFrame]], sizes: [String: CGSize]) -> (csv: String, rows: [Fitts.Row]) {
        var rows: [Fitts.Row] = []
        for (screen, targets) in frames.sorted(by: { $0.key < $1.key }) where screen.hasSuffix("-light") {
            guard let size = sizes[screen] else { continue }
            let centre = ("centre", CGRect(x: size.width / 2 - 1, y: size.height / 2 - 1, width: 2, height: 2))
            let byID = Dictionary(targets.map { ($0.id, $0.rect) }, uniquingKeysWith: { a, _ in a })
            for t in targets where !["hero", "fields", "changes"].contains(t.id) {
                rows.append(Fitts.row(screen: screen, target: (t.id, t.rect), from: centre, minimum: Double(Theme.minTarget)))
            }
            if let hero = byID["hero"], let back = byID["imBack"] {
                rows.append(Fitts.row(screen: screen, target: ("imBack", back), from: ("hero", hero), minimum: Double(Theme.minTarget)))
            }
        }
        var csv = "screen,target,from,distance_pt,width_pt,id_bits,mt_s,too_small\n"
        for r in rows {
            csv += "\(r.screen),\(r.target),\(r.from),\(fmt(r.distance)),\(fmt(r.width)),\(fmt(r.id)),\(fmt(r.time)),\(r.tooSmall)\n"
        }
        return (csv, rows)
    }

    static func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
}
