import Foundation

/// Dependent measures derived from the study log.
///
/// Ground truth comes from the dashboards' scenario events (source "scenario"), which
/// the pages send to Relay as each key event happens. Measures anchored to them work in
/// every condition, including the baseline without Relay's views.
public enum StudyMeasures {
    /// A key event counts as noticed in time when the "noticed" mark follows within this.
    public static let hitWindow: TimeInterval = 60
    /// Relay's report of a key event must come within this long to count as a detection.
    public static let detectWindow: TimeInterval = 30

    public struct Row: Equatable, Sendable {
        public var participant: String
        public var condition: String
        /// "Noticed update" mark − the earliest key event not yet noticed. Without scenario
        /// events, the most recent important update Relay reported is the anchor instead.
        public var timesToNotice: [Double] = []
        /// "Participant returned" → next "resumed monitoring".
        public var resumptionLags: [Double] = []
        /// "Participant left" → the camera opening Relay's view (camera switches only).
        public var switchLatencies: [Double] = []
        /// Automatic (camera) switches, and those marked false.
        public var switches = 0
        public var falseSwitches = 0
        /// The participant left and the camera did not switch before they returned.
        public var cameraMisses = 0
        public var recapDwell: [Double] = []
        /// Key events shown, and those noticed within `hitWindow`.
        public var scenarioEvents = 0
        public var hits = 0
        /// Key event → Relay's first important report of it.
        public var detectionLatencies: [Double] = []
        /// Relay's important reports while a scenario ran, and those that match a key event.
        public var reports = 0
        public var matchedReports = 0
        /// Researcher scores of "what changed?" probes: 1, 0.5 or 0.
        public var probeScores: [Double] = []

        public init(participant: String, condition: String) {
            self.participant = participant
            self.condition = condition
        }

        /// Rates are nil (empty in the CSV) when there was nothing to divide by.
        static func rate(_ a: Int, _ b: Int) -> Double? { b == 0 ? nil : Double(a) / Double(b) }
        public var falseSwitchRate: Double? { Self.rate(falseSwitches, switches) }
        public var hitRate: Double? { Self.rate(hits, scenarioEvents) }
        public var missRate: Double? { hitRate.map { 1 - $0 } }
        public var detectionRate: Double? { Self.rate(detectionLatencies.count, scenarioEvents) }
        public var precision: Double? { Self.rate(matchedReports, reports) }
        public var probeAccuracy: Double? { StudyMeasures.mean(probeScores) }
    }

    static func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }

    static func isReport(_ e: StudyEntry) -> Bool {
        e.source == "relay" && e.kind == "update-detected" && !e.detail.hasPrefix("normal")
    }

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
        return keys.map { row(groups[$0]!) }
    }

    static func row(_ es: [StudyEntry]) -> Row {
        var row = Row(participant: es[0].participant, condition: es[0].condition)
        let events = es.filter { $0.source == "scenario" && $0.kind == "scenario-event" }
        row.scenarioEvents = events.count

        // Detection: the first important report of each key event within `detectWindow`.
        // When the dashboard said what changed, the report must mention the new value, so a
        // report about something else (noise, or an older change) does not count.
        func reports(_ r: StudyEntry, _ e: StudyEntry) -> Bool {
            guard r.at >= e.at, r.at.timeIntervalSince(e.at) <= detectWindow else { return false }
            guard let value = scenarioValue(e) else { return true }
            return Layout.normalize(r.detail).contains(Layout.normalize(value))
        }
        for e in events {
            if let r = es.first(where: { isReport($0) && reports($0, e) }) {
                row.detectionLatencies.append(r.at.timeIntervalSince(e.at))
            }
        }
        // Precision: reports while a scenario ran that report some key event.
        if let first = events.first {
            let end = es.last { $0.source == "scenario" && $0.kind == "scenario-end" }?.at ?? es.last!.at
            for r in es where isReport(r) && r.at >= first.at && r.at <= end.addingTimeInterval(detectWindow) {
                row.reports += 1
                if events.contains(where: { reports(r, $0) }) { row.matchedReports += 1 }
            }
        }

        var pending: [Date] = []
        var lastReport: Date?, returned: Date?, left: Date?
        var cameraSwitchedSinceLeft = false
        for e in es {
            switch (e.source, e.kind) {
            case ("scenario", "scenario-event"):
                pending.append(e.at)
            case ("relay", "update-detected") where isReport(e):
                lastReport = e.at
            case ("researcher", "noticed-update"):
                if let earliest = pending.first {
                    row.timesToNotice.append(e.at.timeIntervalSince(earliest))
                    row.hits += pending.filter { e.at.timeIntervalSince($0) <= hitWindow }.count
                    pending.removeAll()
                } else if events.isEmpty, let u = lastReport {
                    row.timesToNotice.append(e.at.timeIntervalSince(u))
                    lastReport = nil
                }
            case ("researcher", "participant-away"):
                left = e.at
                cameraSwitchedSinceLeft = false
            case ("researcher", "participant-returned"):
                if left != nil, !cameraSwitchedSinceLeft, row.condition == "camera" { row.cameraMisses += 1 }
                left = nil
                returned = e.at
            case ("researcher", "resumed-task"):
                if let r = returned { row.resumptionLags.append(e.at.timeIntervalSince(r)); returned = nil }
            case ("relay", "monitor-on") where e.detail.hasPrefix("camera"):
                row.switches += 1
                cameraSwitchedSinceLeft = true
                if let l = left { row.switchLatencies.append(e.at.timeIntervalSince(l)); left = nil }
            case (_, "false-switch"):
                row.falseSwitches += 1
            case ("researcher", "probe-score"):
                if let score = ["correct": 1.0, "partial": 0.5, "wrong": 0.0][e.detail] { row.probeScores.append(score) }
            case ("relay", "recap-dismissed"):
                // "visible=3.4s", optionally followed by how it closed.
                if let range = e.detail.range(of: #"visible=([\d.]+)s"#, options: .regularExpression),
                   let v = Double(e.detail[range].dropFirst("visible=".count).dropLast()) {
                    row.recapDwell.append(v)
                }
            default: break
            }
        }
        return row
    }

    /// The new value a scenario event reported, if it said.
    static func scenarioValue(_ e: StudyEntry) -> String? {
        (try? JSONSerialization.jsonObject(with: Data(e.detail.utf8)) as? [String: Any])?["value"] as? String
    }

    /// What the participant should have noticed at a probe: the key events since they
    /// last noticed something (or since the scenario started), for scoring the answer.
    public static func probeAnswer(_ entries: [StudyEntry]) -> [String] {
        var since: [StudyEntry] = []
        for e in entries.sorted(by: { $0.at < $1.at }) {
            if e.source == "scenario", e.kind == "scenario-start" { since.removeAll() }
            if e.source == "researcher", e.kind == "noticed-update" || e.kind == "probe-score" { since.removeAll() }
            if e.source == "scenario", e.kind == "scenario-event" { since.append(e) }
        }
        return since.compactMap { e in
            guard let object = try? JSONSerialization.jsonObject(with: Data(e.detail.utf8)) as? [String: Any] else { return nil }
            let field = object["field"] as? String ?? "?", value = object["value"] as? String ?? "?"
            return "\(field): \(value)"
        }
    }

    /// CSV for analysis/analyze.py: one line per participant and condition, means in seconds.
    public static func csv(_ rows: [Row]) -> String {
        func f(_ x: Double?) -> String { x.map { String(format: "%.3f", $0) } ?? "" }
        var out = "participant,condition,time_to_notice_s,resumption_lag_s,switch_latency_s,switches,false_switches,false_switch_rate,"
            + "recap_dwell_s,n_notice,scenario_events,hit_rate,miss_rate,detection_rate,detection_latency_s,precision,"
            + "camera_misses,probe_accuracy,n_probes\n"
        for r in rows {
            out += [r.participant, r.condition, f(mean(r.timesToNotice)), f(mean(r.resumptionLags)), f(mean(r.switchLatencies)),
                    "\(r.switches)", "\(r.falseSwitches)", f(r.falseSwitchRate), f(mean(r.recapDwell)), "\(r.timesToNotice.count)",
                    "\(r.scenarioEvents)", f(r.hitRate), f(r.missRate), f(r.detectionRate), f(mean(r.detectionLatencies)),
                    f(r.precision), "\(r.cameraMisses)", f(r.probeAccuracy), "\(r.probeScores.count)"]
                .joined(separator: ",") + "\n"
        }
        return out
    }
}
