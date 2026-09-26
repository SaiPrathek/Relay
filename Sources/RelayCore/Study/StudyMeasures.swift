import Foundation

/// Dependent measures derived from the study log.
public enum StudyMeasures {
    public struct Row: Equatable, Sendable {
        public var participant: String
        public var condition: String
        /// Researcher "noticed update" − the most recent important update Relay reported before it.
        public var timesToNotice: [Double]
        /// "Participant returned" → next "resumed monitoring".
        public var resumptionLags: [Double]
        /// Researcher "participant left" → Relay's view opening (camera mode's latency).
        public var switchLatencies: [Double]
        public var switches: Int
        public var falseSwitches: Int
        public var recapDwell: [Double]

        public var falseSwitchRate: Double { switches == 0 ? 0 : Double(falseSwitches) / Double(switches) }
    }

    static func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }

    /// One row per participant and condition, in log order.
    public static func rows(_ entries: [StudyEntry]) -> [Row] {
        var keys: [String] = []
        var groups: [String: [StudyEntry]] = [:]
        // Stable: entries with the same time keep their log order.
        for e in entries.enumerated().sorted(by: { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }).map(\.element) {
            let key = e.participant + "\u{1F}" + e.condition
            if groups[key] == nil { keys.append(key) }
            groups[key, default: []].append(e)
        }
        return keys.map { key in
            let es = groups[key]!
            var row = Row(participant: es[0].participant, condition: es[0].condition, timesToNotice: [], resumptionLags: [],
                          switchLatencies: [], switches: 0, falseSwitches: 0, recapDwell: [])
            var lastUpdate: Date?, returned: Date?, left: Date?
            for e in es {
                switch (e.source, e.kind) {
                case ("relay", "update-detected") where !e.detail.hasPrefix("normal"):
                    lastUpdate = e.at
                case ("researcher", "noticed-update"):
                    if let u = lastUpdate { row.timesToNotice.append(e.at.timeIntervalSince(u)); lastUpdate = nil }
                case ("researcher", "participant-returned"):
                    returned = e.at
                case ("researcher", "resumed-task"):
                    if let r = returned { row.resumptionLags.append(e.at.timeIntervalSince(r)); returned = nil }
                case ("researcher", "participant-away"):
                    left = e.at
                case ("relay", "monitor-on"):
                    row.switches += 1
                    if let l = left { row.switchLatencies.append(e.at.timeIntervalSince(l)); left = nil }
                case ("researcher", "false-switch"):
                    row.falseSwitches += 1
                case ("relay", "recap-dismissed"):
                    if let v = Double(e.detail.replacingOccurrences(of: "visible=", with: "").replacingOccurrences(of: "s", with: "")) {
                        row.recapDwell.append(v)
                    }
                default: break
                }
            }
            return row
        }
    }

    /// CSV for analysis/analyze.py: one line per participant and condition, means in seconds.
    public static func csv(_ rows: [Row]) -> String {
        func f(_ x: Double?) -> String { x.map { String(format: "%.3f", $0) } ?? "" }
        var out = "participant,condition,time_to_notice_s,resumption_lag_s,switch_latency_s,switches,false_switches,false_switch_rate,recap_dwell_s,n_notice\n"
        for r in rows {
            out += [r.participant, r.condition, f(mean(r.timesToNotice)), f(mean(r.resumptionLags)), f(mean(r.switchLatencies)),
                    "\(r.switches)", "\(r.falseSwitches)", f(r.falseSwitchRate), f(mean(r.recapDwell)), "\(r.timesToNotice.count)"]
                .joined(separator: ",") + "\n"
        }
        return out
    }
}
