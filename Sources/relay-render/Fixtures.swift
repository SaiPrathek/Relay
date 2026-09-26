import Foundation
import RelayCore

/// Deterministic scenarios, run through the real Timeline, SnapshotStore and Recap.
struct Fixture {
    var name: String
    var appName: String
    var timeline = Timeline()
    var store = SnapshotStore()
    var awayAt: Date
    var now: Date
    var bookmarked: Set<UUID> = []

    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)  // fixed, so renders are identical run to run
    static let format = TimeFormatting(timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "en_US"))

    /// Applies a reading at `t` seconds and records its updates.
    mutating func read(_ t: TimeInterval, _ headline: String, _ fields: [(String, String)]) {
        let at = Fixture.t0.addingTimeInterval(t)
        let commit = store.commitModel(Snapshot(headline: headline, fields: fields.map { StatusField(label: $0.0, value: $0.1) }, at: at), now: at)
        timeline.setSnapshot(commit.current)
        for u in commit.updates { timeline.record(u, now: at) }
    }

    mutating func line(_ t: TimeInterval, _ text: String, _ importance: Importance) {
        timeline.record(RelayUpdate(at: Fixture.t0.addingTimeInterval(t), title: text, detail: "Appeared on screen",
                                    importance: importance), now: Fixture.t0.addingTimeInterval(t))
    }

    var recap: Recap { Recap(updates: timeline.updates, awayAt: awayAt, returnedAt: now) }

    static let flights: Fixture = {
        var f = Fixture(name: "flights", appName: "Google Chrome", awayAt: t0.addingTimeInterval(60), now: t0.addingTimeInterval(262))
        // Standby from 0 s; tracking starts at 45 s and recovers the delay seen at 40 s.
        f.read(0, "RA 218 · Gate B12 · On time", [("Flight", "RA 218 to Lisbon"), ("Gate", "B12"), ("Status", "On time"), ("Departs", "14:40")])
        f.read(40, "RA 218 · Gate B12 · Delayed", [("Flight", "RA 218 to Lisbon"), ("Gate", "B12"), ("Status", "Delayed"), ("Departs", "15:05")])
        f.timeline.startTracking(at: t0.addingTimeInterval(45))
        f.read(120, "RA 218 · Gate B18 · Delayed", [("Flight", "RA 218 to Lisbon"), ("Gate", "B18"), ("Status", "Delayed"), ("Departs", "15:05")])
        f.read(250, "RA 218 · Gate B18 · Boarding", [("Flight", "RA 218 to Lisbon"), ("Gate", "B18"), ("Status", "Boarding"), ("Departs", "15:05")])
        if let first = f.timeline.updates.first(where: { $0.title.contains("Gate") }) { f.bookmarked.insert(first.id) }
        return f
    }()

    /// The simulated coding task from research log I-19/I-20.
    static let claudeTask: Fixture = {
        var f = Fixture(name: "claude-task", appName: "Claude", awayAt: t0.addingTimeInterval(20), now: t0.addingTimeInterval(345))
        f.timeline.startTracking(at: t0)
        f.read(0, "Migrate payments-service to Swift 6", [("Status", "RUNNING"), ("Phase", "1/5 Scanning repository"), ("Files", "0/37"), ("Tests", "—")])
        f.read(60, "Migrate payments-service to Swift 6", [("Status", "RUNNING"), ("Phase", "2/5 Rewriting annotations"), ("Files", "37/37"), ("Tests", "—")])
        f.line(139, "WARNING: 3 deprecation warnings in LedgerStore.swift", .important)
        f.read(160, "Migrate payments-service to Swift 6", [("Status", "RUNNING"), ("Phase", "3/5 Build succeeded"), ("Files", "37/37"), ("Tests", "—")])
        f.read(210, "Migrate payments-service to Swift 6", [("Status", "RUNNING"), ("Phase", "4/5 Running tests"), ("Files", "37/37"), ("Tests", "96/248 passed")])
        f.line(239, "ERROR: TEST FAILED RefundTests.testPartialRefundRounding", .action)
        f.read(290, "Migrate payments-service to Swift 6", [("Status", "RUNNING"), ("Phase", "4/5 Re-running tests"), ("Files", "37/37"), ("Tests", "248/248 passed")])
        f.line(339, "TASK COMPLETE - 37 files changed, all 248 tests pass", .action)
        f.read(340, "Migrate payments-service to Swift 6", [("Status", "DONE - waiting for your review"), ("Phase", "5/5 Summary written"), ("Files", "37/37"), ("Tests", "248/248 passed")])
        return f
    }()

    /// A price that ticks without anything important happening.
    static let markets: Fixture = {
        var f = Fixture(name: "markets", appName: "Google Chrome", awayAt: t0.addingTimeInterval(20), now: t0.addingTimeInterval(200))
        f.timeline.startTracking(at: t0)
        var price = 182.40
        f.read(0, "ACME · $182.40", [("Price", "$182.40"), ("Alert", "above $185 · not triggered")])
        for i in 1...6 {
            price += 0.35
            f.read(Double(i) * 25, String(format: "ACME · $%.2f", price), [("Price", String(format: "$%.2f", price)), ("Alert", "above $185 · not triggered")])
        }
        return f
    }()

    static let empty: Fixture = {
        var f = Fixture(name: "empty", appName: "Google Chrome", awayAt: t0.addingTimeInterval(5), now: t0.addingTimeInterval(8))
        f.timeline.startTracking(at: t0)
        return f
    }()

    static let all = [flights, claudeTask, markets, empty]

    func monitorState(distance: GlanceSizing.Distance = .desk, cause: SwitchCause? = nil, problem: String? = nil,
                      minImportance: Importance = .normal) -> MonitorState {
        MonitorState.build(appName: appName, timeline: timeline, store: store, awayAt: awayAt, lookback: .sinceAway,
                           minImportance: minImportance, bookmarked: bookmarked,
                           live: .init(lastScreenChangeAt: now.addingTimeInterval(-2), lastReadAt: now.addingTimeInterval(-6),
                                       problem: problem),
                           glance: GlanceSizing(distance: distance.metres), now: now, cause: cause, format: Fixture.format)
    }
}
