import CoreText
import Foundation
import Testing
@testable import RelayCore

let t0 = Date(timeIntervalSince1970: 1_000_000)
func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

@Suite struct TimelineTests {
    @Test func rollingBufferKeepsOnlyLastThirtySecondsBeforeTracking() {
        var t = Timeline()
        t.record(RelayUpdate(at: at(0), title: "old"), now: at(0))
        t.record(RelayUpdate(at: at(20), title: "recent"), now: at(20))
        t.record(RelayUpdate(at: at(45), title: "newest"), now: at(45))
        #expect(t.updates.map(\.title) == ["recent", "newest"])
    }

    @Test func trackingKeepsPretrackingContextAndEverythingAfter() {
        var t = Timeline()
        t.record(RelayUpdate(at: at(10), title: "just before"), now: at(10))
        t.startTracking(at: at(25))
        t.record(RelayUpdate(at: at(100), title: "later"), now: at(100))
        t.record(RelayUpdate(at: at(500), title: "much later"), now: at(500))
        #expect(t.updates.map(\.title) == ["just before", "later", "much later"])
        #expect(t.beforeTracking.map(\.title) == ["just before"])
    }

    @Test func stoppingReturnsToRollingBuffer() {
        var t = Timeline()
        t.startTracking(at: at(0))
        t.record(RelayUpdate(at: at(5), title: "a"), now: at(5))
        t.stopTracking(at: at(100))
        #expect(t.updates.isEmpty)
        #expect(!t.isTracking)
    }

    @Test func lateSnapshotDoesNotRegress() {
        var t = Timeline()
        t.setSnapshot(Snapshot(headline: "new", fields: [], at: at(10)))
        t.setSnapshot(Snapshot(headline: "stale", fields: [], at: at(5)))
        #expect(t.snapshot?.headline == "new")
    }

    @Test func duplicateUpdatesAreIgnored() {
        var t = Timeline()
        let u = RelayUpdate(at: at(1), title: "x")
        t.record(u, now: at(1))
        t.record(u, now: at(2))
        #expect(t.updates.count == 1)
    }
}

@Suite struct RecapTests {
    @Test func separatesContextAndCondensesRoutineUpdates() {
        let updates = [
            RelayUpdate(at: at(-40), title: "too early"),
            RelayUpdate(at: at(-10), title: "context"),
            RelayUpdate(at: at(5), title: "price 1"),
            RelayUpdate(at: at(10), title: "gate changed", importance: .important),
            RelayUpdate(at: at(15), title: "price 2"),
            RelayUpdate(at: at(20), title: "boarding", importance: .action),
            RelayUpdate(at: at(99), title: "after return"),
        ]
        let r = Recap(updates: updates, awayAt: at(0), returnedAt: at(30))
        #expect(r.earlier.map(\.title) == ["context"])
        #expect(r.during.map(\.title) == ["gate changed", "price 2", "boarding"])
        #expect(r.total == 4)
    }

    @Test func emptyWhenNothingHappened() {
        let r = Recap(updates: [], awayAt: at(0), returnedAt: at(30))
        #expect(r.isEmpty)
    }
}

@Suite struct AttentionTests {
    @Test func cameraSwitchesOnlyAfterDebounce() {
        var a = Attention(mode: .camera)
        #expect(a.signal(present: false, now: at(0)) == nil)
        #expect(a.signal(present: false, now: at(2)) == nil)
        #expect(a.signal(present: false, now: at(3.1)) == .leftScreen(at: at(3.1)))
        #expect(a.monitoring)
        #expect(a.signal(present: true, now: at(10)) == nil)
        #expect(a.signal(present: true, now: at(11.6)) == .returned(awayAt: at(3.1), at: at(11.6)))
        #expect(!a.monitoring)
    }

    @Test func briefGlanceDoesNotSwitch() {
        var a = Attention(mode: .camera)
        a.signal(present: false, now: at(0))
        a.signal(present: true, now: at(1))
        a.signal(present: false, now: at(2))
        #expect(a.signal(present: false, now: at(4)) == nil)
        #expect(!a.monitoring)
    }

    @Test func uncertainSignalResetsPendingSwitch() {
        var a = Attention(mode: .camera)
        a.signal(present: false, now: at(0))
        a.signal(present: nil, now: at(2))
        #expect(a.uncertain)
        #expect(a.signal(present: false, now: at(3.5)) == nil)
    }

    @Test func manualToggleHoldsUntilResumed() {
        var a = Attention(mode: .camera)
        #expect(a.toggle(now: at(0)) == .leftScreen(at: at(0)))
        #expect(a.override)
        a.signal(present: true, now: at(1))
        #expect(a.signal(present: true, now: at(5)) == nil)
        #expect(a.monitoring)
        a.resumeAutomatic()
        a.signal(present: true, now: at(6))
        #expect(a.signal(present: true, now: at(8)) == .returned(awayAt: at(0), at: at(8)))
    }

    @Test func manualModeIgnoresCamera() {
        var a = Attention(mode: .manual)
        a.signal(present: false, now: at(0))
        #expect(a.signal(present: false, now: at(10)) == nil)
        #expect(a.toggle(now: at(11)) == .leftScreen(at: at(11)))
        #expect(!a.override)
    }
}

@Suite struct ScreenReadingTests {
    func response(_ text: String, stop: String = "end_turn") -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "stop_reason": stop,
            "content": [["type": "text", "text": text]],
        ])
    }

    @Test func parsesStructuredObservation() throws {
        let text = #"{"headline":"Gate B18 · Boarding","fields":[{"label":"Gate","value":"B18"}],"changes":[{"title":"Gate changed","detail":"B12 to B18","importance":"important"}],"confidence":"high"}"#
        let o = try ScreenReading.parse(status: 200, data: response(text))
        #expect(o.headline == "Gate B18 · Boarding")
        #expect(o.updates(since: nil, at: at(0)).first?.importance == .important)
    }

    @Test func refusalAndErrorsAreReported() {
        #expect(throws: ScreenReadingError.refused) {
            try ScreenReading.parse(status: 200, data: response("", stop: "refusal"))
        }
        let err = try! JSONSerialization.data(withJSONObject: ["error": ["message": "bad key"]])
        #expect(throws: ScreenReadingError.http(status: 401, message: "bad key")) {
            try ScreenReading.parse(status: 401, data: err)
        }
        #expect(throws: ScreenReadingError.self) {
            try ScreenReading.parse(status: 200, data: response("not json"))
        }
    }

    @Test func requestCarriesImageSchemaAndFallback() throws {
        let body = try ScreenReading.requestBody(jpeg: Data([1, 2, 3]), windowTitle: "Flights", previous: nil, model: "claude-opus-5")
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "claude-opus-5")
        #expect(json["fallbacks"] as? String == "default")
        let format = (json["output_config"] as? [String: Any])?["format"] as? [String: Any]
        #expect(format?["type"] as? String == "json_schema")
        let content = ((json["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]) ?? []
        #expect(content.first?["type"] as? String == "image")
        let req = ScreenReading.request(body: body, apiKey: "k")
        #expect(req.value(forHTTPHeaderField: "anthropic-beta") == ScreenReading.betaHeader)
    }
}

@Suite struct ChangeGateTests {
    @Test func sendsFirstFrameThenOnlyRealChanges() {
        var g = ChangeGate(threshold: 2, refreshInterval: 60)
        let a = [UInt8](repeating: 100, count: 64)
        #expect(g.shouldSend(a, now: at(0)))
        g.markSent(a, now: at(0))
        #expect(!g.shouldSend(a, now: at(5)))
        var b = a
        for i in 0..<16 { b[i] = 200 }
        #expect(g.shouldSend(b, now: at(6)))
        #expect(g.shouldSend(a, now: at(61)))
    }
}

@Suite struct LocalReadingTests {
    @Test func requestUsesSharedSchemaAndImage() throws {
        let body = try LocalReading.requestBody(jpeg: Data([9]), windowTitle: "Flights", previous: nil, model: "qwen3.5:9b")
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "qwen3.5:9b")
        #expect(json["stream"] as? Bool == false)
        #expect((json["format"] as? [String: Any])?["type"] as? String == "object")
        let user = (json["messages"] as? [[String: Any]])?.last
        #expect((user?["images"] as? [String])?.first == Data([9]).base64EncodedString())
    }

    @Test func parsesReplyAndReportsMissingModel() throws {
        let reply = try JSONSerialization.data(withJSONObject: [
            "message": ["role": "assistant", "content": #"{"headline":"1 — 1","fields":[],"changes":[],"confidence":"high"}"#],
            "done_reason": "stop",
        ])
        #expect(try LocalReading.parse(status: 200, data: reply, model: "m").headline == "1 — 1")
        let missing = try JSONSerialization.data(withJSONObject: ["error": "model 'm' not found"])
        #expect(throws: ScreenReadingError.localModelMissing("m")) {
            try LocalReading.parse(status: 404, data: missing, model: "m")
        }
    }
}

@Suite struct ChangeDetectorTests {
    func snap(_ fields: [(String, String)]) -> Snapshot {
        Snapshot(headline: "h", fields: fields.map { StatusField(label: $0.0, value: $0.1) }, at: at(0))
    }

    @Test func findsFieldChangesAndRanksThem() {
        let before = snap([("Gate", "B12"), ("Estimated", "18:40"), ("Status", "On time")])
        let after = snap([("Gate", "B18"), ("Estimated", "19:00"), ("Status", "Boarding")])
        let u = ChangeDetector.updates(previous: before, current: after, described: [], at: at(1))
        #expect(u.count == 1)
        #expect(u[0].importance == .action)
        #expect(u[0].title == "Status: On time → Boarding")
        #expect(u[0].detail.contains("Gate B12 → B18"))
    }

    @Test func ignoresFormattingAndLabelCase() {
        let u = ChangeDetector.updates(previous: snap([("Score", "1 - 1")]), current: snap([("score", "1–1")]),
                                       described: [], at: at(1))
        #expect(u.isEmpty)
    }

    @Test func firstReadingIsOneRoutineUpdate() {
        let u = ChangeDetector.updates(previous: nil, current: snap([("Gate", "B12")]), described: [], at: at(0))
        #expect(u.count == 1 && u[0].importance == .normal)
    }

    @Test func prefersModelDescribedChanges() {
        let described = [ScreenObservation.Change(title: "Goal", detail: "1 — 0", importance: .important)]
        let u = ChangeDetector.updates(previous: snap([]), current: snap([]), described: described, at: at(1))
        #expect(u.map(\.title) == ["Goal"])
    }

    /// From I-19: a failed test in a routine field was hidden from the recap.
    @Test func ratesFailuresWarningsAndCompletionByValue() {
        let rate = { ChangeDetector.importance(label: "Tests run", value: $0) }
        #expect(rate("X Test failed: RefundTests.testPartialRefundRounding") == .action)
        #expect(rate("ERROR: build stopped") == .action)
        #expect(rate("DONE - waiting for your review") == .action)
        #expect(rate("TASK COMPLETE - 37 files changed") == .action)
        #expect(rate("3 deprecation warnings in LedgerStore.swift") == .important)
        #expect(rate("96/248 passed") == .normal)
        #expect(rate("248 passed, 0 errors") == .normal)
        #expect(rate("Phase 2/5 done") == .normal)
    }
}

@Suite struct ChangeDetectorEdgeTests {
    @Test func newImportantFactAndHeadlineActionAreReported() {
        let before = Snapshot(headline: "ACME · $184.70", fields: [StatusField(label: "Price", value: "$184.70")], at: at(0))
        let after = Snapshot(headline: "ACME · $185.20 · Alert triggered",
                             fields: [StatusField(label: "Price", value: "$185.20")], at: at(1))
        let u = ChangeDetector.updates(previous: before, current: after, described: [], at: at(1))
        #expect(u.first?.importance == .action)
        let goal = ChangeDetector.updates(
            previous: Snapshot(headline: "0-0", fields: [], at: at(0)),
            current: Snapshot(headline: "1-0", fields: [StatusField(label: "Score", value: "1 - 0")], at: at(1)),
            described: [], at: at(1))
        #expect(goal.first?.title == "Score: 1 - 0")
        #expect(goal.first?.importance == .important)
    }
}

@Suite struct PresenceSmootherTests {
    @Test func strayReadingsDoNotFlipTheSignal() {
        var p = PresenceSmoother()
        var t = 0.0
        for _ in 0..<8 { _ = p.add(true, now: at(t)); t += 0.25 }
        // Away, with one stray face detection in the middle.
        var last: Bool?
        for i in 0..<12 { last = p.add(i == 5 ? true : false, now: at(t)); t += 0.25 }
        #expect(last == false)
        var a = Attention(mode: .camera)
        var q = PresenceSmoother()
        var switched = false
        for i in 0..<40 {
            let raw: Bool = i % 7 == 3 // mostly away, occasional false face
            if a.signal(present: q.add(raw, now: at(Double(i) * 0.25)), now: at(Double(i) * 0.25)) != nil { switched = true }
        }
        #expect(switched)
    }

    @Test func mostlyUnknownIsUncertain() {
        var p = PresenceSmoother()
        _ = p.add(true, now: at(0))
        _ = p.add(nil, now: at(0.25))
        #expect(p.add(nil, now: at(0.5)) == nil)
    }
}

// MARK: - Snapshot pipeline

private func box(_ text: String, _ x: Double, _ y: Double, _ w: Double = 0.05, _ h: Double = 0.02) -> TextBox {
    TextBox(text: text, rect: CGRect(x: x, y: y, width: w, height: h))
}

@Suite struct FrameTriggerTests {
    let field = CGRect(x: 0.4, y: 0.2, width: 0.1, height: 0.05)

    func trigger() -> FrameTrigger {
        var t = FrameTrigger()
        t.setRegions([field])
        t.modelStarted(now: at(0))
        return t
    }

    @Test func firstReadingGoesToTheModel() {
        var t = FrameTrigger()
        #expect(t.poll(now: at(0)) == .init(text: false, model: .first))
        t.modelStarted(now: at(0))
        #expect(t.poll(now: at(1)) == nil)
    }

    @Test func waitsForTheWindowToSettle() {
        var t = trigger()
        t.frameChanged(dirty: [CGRect(x: 0.42, y: 0.21, width: 0.02, height: 0.02)], now: at(10))
        #expect(t.poll(now: at(10.2)) == nil)
        t.frameChanged(dirty: [CGRect(x: 0.42, y: 0.21, width: 0.02, height: 0.02)], now: at(10.3))
        #expect(t.poll(now: at(10.6)) == nil)
        #expect(t.poll(now: at(10.75)) == .init(text: true, model: nil))
        #expect(t.poll(now: at(10.9)) == nil)
    }

    @Test func neverSettlingStillReadsAfterMaxWait() {
        var t = trigger()
        var s = 10.0
        var read: FrameTrigger.Read?
        while s < 14, read == nil {
            t.frameChanged(dirty: [field], now: at(s))
            read = t.poll(now: at(s))
            s += 0.25
        }
        #expect(read?.text == true)
        #expect(s <= 13.3)
    }

    @Test func bigChangeRelearnsTheLayout() {
        var t = trigger()
        t.frameChanged(dirty: [CGRect(x: 0, y: 0, width: 1, height: 0.8)], now: at(10))
        #expect(t.poll(now: at(11)) == .init(text: false, model: .layout))
    }

    @Test func smallChangesPilingUpAreNotANewPage() {
        var t = trigger()
        // An animation that never settles, touching a different strip each frame.
        for i in 0..<12 {
            t.frameChanged(dirty: [CGRect(x: 0, y: Double(i) * 0.08, width: 1, height: 0.08)], now: at(10 + Double(i) * 0.25))
        }
        #expect(t.poll(now: at(13.1))?.model != .layout)
        #expect(t.lastSettleReason == .content)
    }

    @Test func outsideChangesAskTheModelAtMostEveryInterval() {
        var t = trigger()
        let elsewhere = CGRect(x: 0.05, y: 0.7, width: 0.2, height: 0.05)
        t.frameChanged(dirty: [elsewhere], now: at(5))
        #expect(t.poll(now: at(6)) == nil)  // model read 6 s ago; waits for the interval
        #expect(t.poll(now: at(30)) == .init(text: false, model: .content))
        t.modelStarted(now: at(30))
        #expect(t.poll(now: at(31)) == nil)
    }

    @Test func constantlyChangingAreasBecomeNoise() {
        var t = trigger()
        let clock = CGRect(x: 0.9, y: 0.02, width: 0.05, height: 0.02)
        for i in 0..<8 {
            t.frameChanged(dirty: [clock], now: at(Double(i)))
            _ = t.poll(now: at(Double(i) + 0.5))
        }
        t.modelStarted(now: at(100))
        t.frameChanged(dirty: [clock], now: at(200))
        // Past the model interval, yet the clock alone no longer asks for a reading.
        #expect(t.poll(now: at(200.5)) == nil)
    }

    @Test func heartbeatReadsEvenWhenNothingChanges() {
        var t = trigger()
        #expect(t.poll(now: at(119)) == nil)
        #expect(t.poll(now: at(121)) == .init(text: false, model: .heartbeat))
    }

    @Test func requestedCheckIsNotRateLimited() {
        var t = trigger()
        t.requestModel(.check)
        #expect(t.poll(now: at(1)) == .init(text: false, model: .check))
    }
}

@Suite struct LayoutTests {
    let screen = [
        box("YOUR FLIGHT", 0.02, 0.12, 0.07),
        box("Gate", 0.40, 0.14, 0.03), box("Status", 0.50, 0.14, 0.04),
        box("B12", 0.40, 0.17, 0.02), box("Delayed", 0.50, 0.17, 0.05),
        box("Your alert: above $185.00 • not triggered", 0.02, 0.24, 0.18),
        // The same gate appears again in a table further down.
        box("Gate", 0.47, 0.30, 0.03), box("RA 218", 0.09, 0.53, 0.03), box("B12", 0.47, 0.53, 0.02),
    ]

    @Test func learnsFieldPositions() {
        let layout = Layout.learn(fields: [
            StatusField(label: "Gate", value: "B12"),
            StatusField(label: "Status", value: "Delayed"),
            StatusField(label: "Alert", value: "above $185.00 • not triggered"),
            StatusField(label: "Terminal", value: "not on screen"),
        ], text: screen)
        #expect(Set(layout.slots.keys) == ["gate", "status", "alert"])
        #expect(layout.slots["alert"]?.prefix == "Your alert: ")
    }

    @Test func readsChangedValuesFromTheSameSpot() {
        let layout = Layout.learn(fields: [
            StatusField(label: "Status", value: "Delayed"),
            StatusField(label: "Alert", value: "above $185.00 • not triggered"),
        ], text: screen)
        var later = screen
        later[4] = box("Final call", 0.50, 0.17, 0.07)
        later[5] = box("Your alert: above $185.00 • TRIGGERED", 0.02, 0.24, 0.17)
        let values = layout.read(later)
        #expect(values["status"] == "Final call")
        #expect(values["alert"] == "above $185.00 • TRIGGERED")
    }

    @Test func slotStopsAtTheNeighbouringColumn() {
        let layout = Layout.learn(fields: [StatusField(label: "Gate", value: "B12")], text: screen)
        let slot = layout.slots["gate"]!.slot
        #expect(slot.maxX < 0.50)
        #expect(!slot.contains(CGPoint(x: 0.525, y: 0.18)))
    }

    @Test func columnsShiftingLeftDoNotLeakIntoANeighbour() {
        // A table row: airline, then gate. A wider status column later shifts both left.
        let row = [box("RA 218", 0.099, 0.528, 0.032), box("Relay Air", 0.387, 0.528, 0.039), box("B12", 0.494, 0.528, 0.019)]
        let layout = Layout.learn(fields: [StatusField(label: "Airline", value: "Relay Air"),
                                           StatusField(label: "Gate", value: "B12")], text: row)
        let shifted = [box("RA 218", 0.094, 0.528, 0.032), box("Relay Air", 0.369, 0.528, 0.038), box("B18", 0.471, 0.528, 0.019)]
        let values = layout.read(shifted)
        #expect(values["airline"] == "Relay Air")
        #expect(values["gate"] == "B18")
    }

    @Test func shortValuesNeedTheirLabelOrProminence() {
        let page = [box("Other matches", 0.7, 0.2, 0.1), box("0 - 0", 0.8, 0.25, 0.03),
                    box("Northside", 0.19, 0.20, 0.07), box("1 -0", 0.35, 0.18, 0.07, 0.04), box("Riverside", 0.52, 0.20, 0.06)]
        // "0 - 0" only appears in a small list elsewhere: not trusted.
        #expect(Layout.learn(fields: [StatusField(label: "Score", value: "0 - 0")], text: page).isEmpty)
        // "1 - 0" is the big score: trusted.
        #expect(!Layout.learn(fields: [StatusField(label: "Score", value: "1 - 0")], text: page).isEmpty)
    }

    @Test func numberLikeValuesKeepTheirShape() {
        #expect(Layout.sameShape("1 - 1", as: "1 - 0"))
        #expect(!Layout.sameShape("-10", as: "1 - 0"))
        #expect(Layout.sameShape("$185.20", as: "$184.70"))
        #expect(Layout.sameShape("B18", as: "B12"))
        #expect(Layout.sameShape("Final call", as: "Delayed"))
    }

    @Test func missingTextIsReportedAsUnreadable() {
        let layout = Layout.learn(fields: [StatusField(label: "Status", value: "Delayed")], text: screen)
        let values = layout.read(screen.filter { $0.text != "Delayed" })
        #expect(values["status"] == .some(nil))
    }

    @Test func matchesAcrossFormatting() {
        let text = [box("Northside", 0.19, 0.20, 0.07), box("1 -0", 0.35, 0.18, 0.07, 0.04), box("Riverside", 0.52, 0.20, 0.06)]
        let layout = Layout.learn(fields: [StatusField(label: "Score", value: "1 — 0")], text: text)
        #expect(layout.slots["score"] != nil)
        var later = text
        later[1] = box("1 - 1", 0.35, 0.18, 0.07, 0.04)
        #expect(layout.read(later)["score"] == "1 - 1")
    }
}

@Suite struct SnapshotStoreTests {
    func store() -> SnapshotStore {
        var s = SnapshotStore()
        _ = s.commitModel(Snapshot(headline: "RA 218 · Gate B12 · Delayed", fields: [
            StatusField(label: "Gate", value: "B12"), StatusField(label: "Status", value: "Delayed"),
        ], at: at(0)))
        return s
    }

    @Test func textChangeCommitsOnlyWhenConfirmed() {
        var s = store()
        let first = s.ingestText(["gate": "B18"], at: at(10))
        #expect(first.commit == nil)
        #expect(first.pending)
        let second = s.ingestText(["gate": "B18"], at: at(10.3))
        #expect(second.commit?.current.value(for: "Gate") == "B18")
        #expect(second.commit?.current.headline == "RA 218 · Gate B18 · Delayed")
        #expect(second.commit?.updates.first?.title == "Gate: B12 → B18")
        #expect(second.commit?.updates.first?.importance == .important)
    }

    @Test func flickerNeverCommits() {
        var s = store()
        _ = s.ingestText(["gate": "B1B"], at: at(10))
        _ = s.ingestText(["gate": "B12"], at: at(10.3))
        _ = s.ingestText(["gate": "B18"], at: at(10.6))
        _ = s.ingestText(["gate": "B12"], at: at(10.9))
        #expect(s.history.count == 1)
    }

    @Test func unreadableFieldsAreReported() {
        var s = store()
        let reads: [String: String?] = ["gate": nil, "status": "Delayed"]
        #expect(s.ingestText(reads, at: at(5)).failed == ["gate"])
    }

    @Test func olderModelReadingDoesNotUndoANewerTextRead() {
        var s = store()
        _ = s.ingestText(["gate": "B18"], at: at(10))
        _ = s.ingestText(["gate": "B18"], at: at(10.3))
        // A model reading of a frame captured at 8 s arrives afterwards.
        let commit = s.commitModel(Snapshot(headline: "RA 218 · Gate B12 · Boarding", fields: [
            StatusField(label: "Gate", value: "B12"), StatusField(label: "Status", value: "Boarding"),
        ], at: at(8)))
        #expect(commit.current.value(for: "Gate") == "B18")
        #expect(commit.current.value(for: "Status") == "Boarding")
        #expect(commit.updates.first?.importance == .action)
    }

    @Test func stateAtAnEarlierTime() {
        var s = store()
        _ = s.ingestText(["status": "Boarding"], at: at(20))
        _ = s.ingestText(["status": "Boarding"], at: at(21))
        #expect(s.state(at: at(10))?.value(for: "Status") == "Delayed")
        #expect(s.state(at: at(30))?.value(for: "Status") == "Boarding")
        #expect(s.state(at: at(-5)) == nil)
    }

    @Test func retentionKeepsTheBaselineForTheWindow() {
        var s = SnapshotStore(requiredReads: 1, retention: 60)
        _ = s.commitModel(Snapshot(headline: "a", fields: [StatusField(label: "Score", value: "0-0")], at: at(0)))
        for (i, score) in ["1-0", "2-0", "3-0"].enumerated() {
            _ = s.ingestText(["score": score], at: at(Double(i + 1) * 50))
        }
        #expect(s.history.count == 3)
        #expect(s.state(at: at(90))?.value(for: "Score") == "1-0")
    }

    @Test func snapshotsRoundTripAsJSON() throws {
        let snap = Snapshot(headline: "h", fields: [StatusField(label: "Gate", value: "B18")], at: at(1), source: .text)
        let data = try JSONEncoder().encode(snap)
        #expect(try JSONDecoder().decode(Snapshot.self, from: data) == snap)
        // Snapshots saved before `source` existed still load.
        let old = #"{"headline":"h","fields":[],"at":0}"#.data(using: .utf8)!
        #expect(try JSONDecoder().decode(Snapshot.self, from: old).source == .model)
    }
}

@Suite struct DeltaEngineTests {
    @Test func netChangeOverAWindow() {
        var s = SnapshotStore(requiredReads: 1)
        _ = s.commitModel(Snapshot(headline: "h", fields: [
            StatusField(label: "Gate", value: "B12"), StatusField(label: "Status", value: "On time"),
        ], at: at(0)))
        _ = s.ingestText(["gate": "B18"], at: at(40))
        _ = s.ingestText(["status": "Delayed"], at: at(50))
        _ = s.ingestText(["status": "On time"], at: at(55))
        let lastMinute = DeltaEngine.fieldDeltas(since: at(0), in: s)
        #expect(lastMinute == [DeltaEngine.FieldDelta(label: "Gate", before: "B12", after: "B18", importance: .important)])
        #expect(DeltaEngine.fieldDeltas(since: at(45), in: s).isEmpty)
    }

    @Test func updatesInWindowFilteredByImportance() {
        let updates = [
            RelayUpdate(at: at(1), title: "old", importance: .action),
            RelayUpdate(at: at(20), title: "routine"),
            RelayUpdate(at: at(25), title: "gate", importance: .important),
        ]
        #expect(DeltaEngine.updates(updates, since: at(10)).map(\.title) == ["gate", "routine"])
        #expect(DeltaEngine.updates(updates, since: at(10), minimum: .important).map(\.title) == ["gate"])
    }

    @Test func routineTicksAreMergedPerField() {
        let updates = [
            RelayUpdate(at: at(1), title: "Price: $182.40 → $182.46", field: "Price"),
            RelayUpdate(at: at(5), title: "Alert: not triggered → TRIGGERED", importance: .action, field: "Alert"),
            RelayUpdate(at: at(9), title: "Price: $182.46 → $185.20", field: "Price"),
            RelayUpdate(at: at(13), title: "Price: $185.20 → $185.23", field: "Price"),
        ]
        let shown = DeltaEngine.updates(updates, since: at(0))
        #expect(shown.map(\.title) == ["Price: $182.40 → $185.23", "Alert: not triggered → TRIGGERED"])
        #expect(shown[0].detail == "3 updates")
        #expect(DeltaEngine.updates(updates, since: at(0), condense: false).count == 4)
    }

    @Test func lookbackStart() {
        #expect(Lookback(seconds: 30).start(now: at(100), awayAt: nil) == at(70))
        #expect(Lookback.sinceAway.start(now: at(100), awayAt: at(40)) == at(40))
        #expect(Lookback.sinceAway.start(now: at(100), awayAt: nil) == nil)
    }
}

@Suite struct TextReaderTests {
    func render(_ items: [(String, CGFloat, CGFloat)]) -> CGImage {
        let w = 900, h = 300
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 26, nil)
        for (text, x, y) in items {
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            ])
            ctx.textPosition = CGPoint(x: x, y: CGFloat(h) - y - 30)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
        }
        return ctx.makeImage()!
    }

    @Test func readsAFieldAgainAfterItChanges() throws {
        let before = try TextReader.read(render([("Gate", 60, 60), ("B12", 60, 110), ("Status", 400, 60), ("Delayed", 400, 110)]))
        let layout = Layout.learn(fields: [StatusField(label: "Gate", value: "B12"),
                                           StatusField(label: "Status", value: "Delayed")], text: before)
        #expect(layout.slots.count == 2)
        let after = try TextReader.read(render([("Gate", 60, 60), ("B18", 60, 110), ("Status", 400, 60), ("Final call", 400, 110)]))
        let values = layout.read(after)
        #expect(values["gate"] == "B18")
        #expect(values["status"] == "Final call")
    }
}

@Suite struct ScreenTextLogTests {
    /// Lines stacked top to bottom, each as wide as its text.
    func boxes(_ lines: [String], x: Double = 0) -> [TextBox] {
        lines.enumerated().map {
            TextBox(text: $0.element, rect: CGRect(x: x, y: Double($0.offset) * 0.05, width: Double($0.element.count) * 0.012, height: 0.04))
        }
    }

    func started(_ lines: [String]) -> ScreenTextLog {
        var log = ScreenTextLog()
        _ = log.ingest(boxes(lines), at: at(0))
        log.closeBaseline()
        return log
    }

    @Test func logsLinesThatAppearAndLeaveAfterTwoReadings() {
        var log = started(["PHASE 4/5 Tests: 96/248 passed"])
        let entry = log.ingest(boxes(["PHASE 4/5 Tests: 96/248 passed", "ERROR: TEST FAILED RefundTests"]), at: at(1))
        let announced = entry.map { log.updates(for: $0).count }
        #expect(announced == 1)
        #expect(entry?.added == ["ERROR: TEST FAILED RefundTests"])
        #expect(log.ingest(boxes(["PHASE 4/5 Tests: 96/248 passed", "ERROR: TEST FAILED RefundTests"]), at: at(2)) == nil)
        // Missing once: not yet removed (text recognition sometimes drops a line).
        #expect(log.ingest(boxes(["Fixing: rounding mode"]), at: at(3))?.removed == [])
        #expect(log.ingest(boxes(["Fixing: rounding mode"]), at: at(4))?.removed.count == 2)
    }

    /// A line shown only briefly still reaches the model and is reported once.
    @Test func briefLinesReachTheModelAndAreReportedOnce() throws {
        var log = started(["Building"])
        let firstEntry = log.ingest(boxes(["Building", "WARNING: 3 deprecations"]), at: at(1))
        let first = try #require(firstEntry)
        #expect(log.updates(for: first).map(\.importance) == [.important])
        for t in [2.0, 3.0] { _ = log.ingest(boxes(["Build succeeded"]), at: at(t)) }
        let secondEntry = log.ingest(boxes(["Build succeeded", "WARNING: 3 deprecations"]), at: at(4))
        let second = try #require(secondEntry)
        #expect(log.updates(for: second).isEmpty)
        #expect(log.unreadLines().map(\.line) == ["Building", "WARNING: 3 deprecations", "Build succeeded", "WARNING: 3 deprecations"])
        log.markRead(through: at(2))
        #expect(log.unreadLines().map(\.line) == ["WARNING: 3 deprecations"])
    }

    /// Text on screen before the first model reading is the starting state, and a
    /// misread timestamp is the same line; a different test failing is not.
    @Test func baselineAndRepeats() {
        var log = ScreenTextLog()
        func announce(_ line: String, _ t: TimeInterval) -> Int {
            guard let entry = log.ingest(boxes([line]), at: at(t)) else { return -1 }
            return log.updates(for: entry).count
        }
        #expect(announce("[15:34:34] TASK COMPLETE", 0) == 0)
        #expect(announce("[15:40:00] ERROR: stale output", 1) == 0)
        log.closeBaseline()
        #expect(announce("[15:48:10] ERROR: TEST FAILED Refund", 2) == 1)
        #expect(announce("[15:48:101 ERROR: TEST FAILED Refund", 50) == 0)
        #expect(announce("ERROR: Test 7 failed", 60) == 1)
        #expect(announce("ERROR: Test 8 failed", 70) == 1)
        #expect(announce("[15:58:10] ERROR: TEST FAILED Refund", 200) == 1)
    }

    /// From the chat-window runs: a ticking status line is logged but is not news; a
    /// one-off number change (a gate) still is.
    @Test func tickingCountersAreNotNews() throws {
        var log = started(["12s • 74 tokens • Thinking", "Gate B12"])
        let firstEntry = log.ingest(boxes(["13s • 101 tokens • Thinking", "Gate B12"]), at: at(1))
        let first = try #require(firstEntry)
        #expect(first.added == ["13s • 101 tokens • Thinking"])  // first number change: could be news
        let secondEntry = log.ingest(boxes(["14s • 178 tokens • Thinking", "Gate B12"]), at: at(2))
        let second = try #require(secondEntry)
        #expect(second.added.isEmpty && second.ticked == ["14s • 178 tokens • Thinking"])
        let gateEntry = log.ingest(boxes(["14s • 178 tokens • Thinking", "Gate B18"]), at: at(3))
        let gate = try #require(gateEntry)
        #expect(gate.added == ["Gate B18"])
    }

    @Test func prosIsNotAnAlertButStatusLinesAre() {
        #expect(ChangeDetector.lineImportance("To get me the error, either open the run and paste the red lines here") == .normal)
        #expect(ChangeDetector.lineImportance("[15:48:10] ERROR: TEST FAILED RefundTests.testPartialRefundRounding") == .action)
        #expect(ChangeDetector.lineImportance("Tests: 12 passed, 0 failed") == .normal)
        #expect(ChangeDetector.lineImportance("Complete the form below") == .normal)
        #expect(ChangeDetector.lineImportance("DONE - waiting for your review") == .action)
        #expect(ChangeDetector.lineImportance("Awaiting disapproval") == .normal)
    }

    /// Replayed from the recorded sessions of 2026-09-26 (research log I-26).
    @Test func recordedLinesAreRatedAndDeduplicatedAsExpected() {
        // Chat prose and host chrome that were rated "needs action" before.
        #expect(ChangeDetector.lineImportance("To get me the error, either:") == .normal)
        #expect(ChangeDetector.lineImportance("error. My guess is that GitHub's machine has an older Xcode and SDK") == .normal)
        // The simulated task's events.
        #expect(ChangeDetector.lineImportance("[15:46:30] WARNING: 3 deprecation war") == .important)
        #expect(ChangeDetector.lineImportance("[15:49:50] TASK COMPLETE - 37 files c") == .action)
        #expect(ChangeDetector.lineImportance("CI: All jobs have failed") == .action)
        // A truncated re-read, and a misread timestamp, are the same event…
        let failed = ScreenTextLog.announceKey("[15:48:10] ERROR: TEST FAILED Refund")
        #expect(ScreenTextLog.sameAnnouncement(failed, ScreenTextLog.announceKey("[15:48:10] ERROR: TEST FAILED")))
        #expect(ScreenTextLog.sameAnnouncement(failed, ScreenTextLog.announceKey("[15:48:101 ERROR: TEST FAILED Refund")))
        // …but the same message at a different time is a new event.
        #expect(!ScreenTextLog.sameAnnouncement(ScreenTextLog.announceKey("[15:31:14] WARNING: 3 deprecation war"),
                                                ScreenTextLog.announceKey("[15:46:30] WARNING: 3 deprecation war")))
    }

    @Test func wrappedLinesAreJoined() {
        let full = TextBox(text: "[15:46:30] WARNING: 3 deprecation war", rect: CGRect(x: 0.05, y: 0.10, width: 0.60, height: 0.03))
        let rest = TextBox(text: "nings in LedgerStore.swift", rect: CGRect(x: 0.05, y: 0.135, width: 0.35, height: 0.03))
        let other = TextBox(text: "[15:46:55] PHASE 3/5 Build succeeded", rect: CGRect(x: 0.05, y: 0.17, width: 0.50, height: 0.03))
        let lines = ScreenTextLog.lines([full, rest, other]).map(\.text)
        #expect(lines == ["[15:46:30] WARNING: 3 deprecation war nings in LedgerStore.swift", "[15:46:55] PHASE 3/5 Build succeeded"])
    }

    @Test func keepsImportantLinesWhenThereAreTooMany() {
        var log = ScreenTextLog()
        _ = log.ingest(boxes((0..<50).map { "note number \($0)" } + ["TEST FAILED x"]), at: at(0))
        let lines = log.unreadLines(limit: 5).map(\.line)
        #expect(lines.count == 5 && lines.contains("TEST FAILED x"))
    }

    @Test func promptListsRecentLines() {
        let text = ScreenReading.userText(windowTitle: "Claude", previous: nil, recent: ["[15:32:54] ERROR: TEST FAILED"])
        #expect(text.contains("ERROR: TEST FAILED"))
        #expect(!ScreenReading.userText(windowTitle: "Claude", previous: nil).contains("appeared"))
    }
}

// MARK: - HCI models and view states (UI overhaul, P1)

@Suite struct GlanceAndMHPTests {
    @Test func glanceSizesFollowVisualAngle() {
        let desk = GlanceSizing(distance: 0.6, millimetresPerPoint: 0.2)
        // h = 2·600·tan(10′) ≈ 3.49 mm cap height → 3.49 / 0.7 / 0.2 ≈ 24.9 pt.
        #expect(abs(desk.capHeight(arcmin: 20) - 3.49) < 0.01)
        #expect(abs(desk.pointSize(arcmin: 20) - 24.9) < 0.1)
        let room = GlanceSizing(distance: 2, millimetresPerPoint: 0.2)
        #expect(abs(room.body / desk.body - 2 / 0.6) < 0.01)
        #expect(desk.hero > desk.body && desk.body > desk.caption)
    }

    @Test func mhpPredictions() {
        #expect(MHP.simpleReaction.typical == 240)
        // Find the hero (1 fixation) and read 4 words, then perceive and decide.
        #expect(MHP.glanceRead(words: 4) == 5 * 230 + 100 + 70)
        let t = Date(timeIntervalSince1970: 0)
        let groups = MHP.fuse([t, t.addingTimeInterval(0.05), t.addingTimeInterval(1)])
        #expect(groups.map(\.count) == [2, 1])
    }
}

@Suite struct ViewStateTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let utc = TimeFormatting(timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "en_US"))

    func timeline(_ updates: [RelayUpdate]) -> Timeline {
        var t = Timeline()
        t.startTracking(at: t0)
        for u in updates { t.record(u, now: u.at) }
        return t
    }

    @Test func monitorLeadsWithTheMostUrgentAndSplitsByAway() {
        let updates = [
            RelayUpdate(at: t0.addingTimeInterval(10), title: "before", importance: .important),
            RelayUpdate(at: t0.addingTimeInterval(30), title: "failed", importance: .action),
            RelayUpdate(at: t0.addingTimeInterval(50), title: "tick"),
        ]
        let s = MonitorState.build(appName: "Claude", timeline: timeline(updates), store: SnapshotStore(),
                                   awayAt: t0.addingTimeInterval(20), lookback: .sinceAway, minImportance: .normal,
                                   bookmarked: [], live: .init(), glance: GlanceSizing(distance: 0.6),
                                   now: t0.addingTimeInterval(55), format: utc)
        #expect(s.hero?.title == "failed")
        #expect(s.hero?.age == "25 s ago")
        #expect(s.whileAway.map(\.title) == ["tick", "failed"])
        #expect(s.beforeLeaving.map(\.title) == ["before"])
        #expect(s.whileAway.allSatisfy(\.isNew) && !s.beforeLeaving[0].isNew && s.newCount == 2)
        #expect(s.headline == "Waiting for the first reading…")
        #expect(s.whileAway[1].spoken == "Needs action, failed, 13:47:10")
    }

    @Test func recapIsInTriageOrder() {
        let updates = [
            RelayUpdate(at: t0.addingTimeInterval(30), title: "gate", importance: .important),
            RelayUpdate(at: t0.addingTimeInterval(40), title: "boarding", importance: .action),
            RelayUpdate(at: t0.addingTimeInterval(50), title: "tick 1"),
            RelayUpdate(at: t0.addingTimeInterval(60), title: "tick 2"),
        ]
        let recap = Recap(updates: updates, awayAt: t0.addingTimeInterval(20), returnedAt: t0.addingTimeInterval(272))
        let s = RecapState.build(recap, bookmarked: [], format: utc)
        #expect(s.during.map(\.title) == ["boarding", "gate", "tick 2"])
        #expect(s.summary == "Away 4 min 12 s · 4 changes, 1 needs action · 1 routine condensed")
    }
}

// MARK: - Performance models and text entry (UI overhaul, P2)

@Suite struct PerformanceModelTests {
    @Test func klmSumsOperators() {
        let klm = KLM(keystroke: 0.2)
        #expect(abs(klm.time(KLM.parse("M P BB")) - (1.35 + 1.1 + 0.2)) < 1e-9)
        // Homing, thinking, typing "abc" and Return.
        #expect(abs(klm.time(KLM.parse("H M K[abc] K")) - (0.4 + 1.35 + 0.8)) < 1e-9)
        #expect(KLM.parse("R(0.5) K").count == 2)
        let times = Dictionary(uniqueKeysWithValues: KLM.tasks.map { ($0.name, klm.time(KLM.parse($0.script))) })
        #expect(times["Set focus: inline field + suggestion"]! < times["Set focus: inline field"]!)
        #expect(times["Set focus: inline field"]! < times["Set focus: alert dialog (before)"]!)
    }

    @Test func hickHymanBits() {
        #expect(abs(HickHyman.bits(choices: 7) - 3) < 1e-9)
        #expect(abs(HickHyman.bits(probabilities: [1, 1, 1]) - HickHyman.bits(choices: 3)) < 1e-9)
        // Uneven use carries less information than the same number of equal choices.
        #expect(HickHyman.bits(probabilities: [8, 1, 1]) < HickHyman.bits(probabilities: [1, 1, 1]))
        // Set Focus moved inline; Hide Toolbar took its place, since the floating bar has no window buttons.
        #expect(MenuSpec.options.items.count == MenuSpec.optionsBefore.items.count)
        #expect(!MenuSpec.options.items.contains { $0.id == "focus" })
    }

    @Test func fittsIndexOfDifficulty() {
        #expect(abs(Fitts.indexOfDifficulty(distance: 300, width: 100) - 2) < 1e-9)
        let row = Fitts.row(screen: "s", target: ("b", CGRect(x: 300, y: 0, width: 20, height: 20)),
                            from: ("a", CGRect(x: 0, y: 0, width: 20, height: 20)))
        #expect(row.distance == 300 && row.width == 20 && row.tooSmall)
        #expect(abs(row.id - 4) < 1e-9)
    }
}

@Suite struct TextEntryTests {
    @Test func msdAndErrorRate() {
        #expect(TextEntryMetrics.msd("kitten", "sitting") == 3)
        #expect(TextEntryMetrics.msd("the quick brown fox", "the quixk brown fox") == 1)
        #expect(abs(TextEntryMetrics.errorRate(presented: "the quick brown fox", transcribed: "the quixk brown fox") - 100.0 / 19) < 1e-9)
        #expect(TextEntryMetrics.msd("", "abc") == 3)
    }

    @Test func wpmAndKspc() {
        // 11 characters in 2 s: (11 − 1) / 2 × 60 / 5 = 60 wpm.
        #expect(TextEntryMetrics.wpm(transcribed: "hello world", seconds: 2) == 60)
        var tracker = KeystrokeTracker()
        let t = Date(timeIntervalSince1970: 0)
        tracker.edit(from: "", to: "R", at: t)
        tracker.edit(from: "R", to: "RA", at: t.addingTimeInterval(0.3))
        tracker.edit(from: "RA", to: "RAx", at: t.addingTimeInterval(0.6))
        tracker.edit(from: "RAx", to: "RA", at: t.addingTimeInterval(0.8))
        tracker.accept(at: t.addingTimeInterval(1.4))
        let s = tracker.summary(final: "RA 218", presented: "RA 218")
        #expect(s.keystrokes == 5 && s.suggestionsAccepted == 1)
        #expect(abs(s.kspc - 5.0 / 6) < 1e-9)
        #expect(s.errorRate == 0)
    }

    @Test func suggestsIdentifiersFromTheScreen() {
        let engine = SuggestionEngine(lines: [
            "RA 218 Lisbon Gate B18 Boarding",
            "RA 305 Porto Gate C2 On time",
            "Departures · SkyPort",
        ])
        let ra = engine.suggest(for: "RA")
        #expect(ra.count <= 3)
        #expect(ra.contains("RA 218") && ra.contains("RA 305"))
        #expect(engine.suggest(for: "Flight li").first == "Flight Lisbon")
        #expect(engine.suggest(for: "Gate ").contains("Gate B18"))
        #expect(engine.suggest(for: "").isEmpty)
    }
}

// MARK: - Evaluation tooling (UI overhaul, P3)

@Suite struct EvaluationTests {
    @Test func balancedLatinSquare() {
        for n in [3, 4] {
            let rows = LatinSquare.balanced(n)
            #expect(rows.count == (n % 2 == 0 ? n : 2 * n))
            // Each condition once per position in every n rows.
            for position in 0..<n {
                #expect(Set(rows.prefix(n).map { $0[position] }).count == n)
            }
            // Each ordered pair of neighbours equally often (first-order carry-over).
            var pairs: [String: Int] = [:]
            for row in rows { for i in 0..<(n - 1) { pairs["\(row[i])>\(row[i + 1])", default: 0] += 1 } }
            #expect(pairs.count == n * (n - 1))
            #expect(Set(pairs.values).count == 1)
        }
    }

    @Test func conditionsAndVariantsAreNotConfounded() {
        // Balanced at 6 and 12 participants (the planned sizes), not only at 18.
        for n in [6, 12, 18] {
            var pairs: [String: Int] = [:], positions: [String: Int] = [:]
            for p in 1...n {
                let plan = LatinSquare.plan(participant: "P\(p)", conditions: ["baseline", "manual", "camera"], variants: ["A", "B", "C"])
                for (i, step) in plan.enumerated() {
                    pairs["\(step.condition)-\(step.variant)", default: 0] += 1
                    positions["\(i)-\(step.variant)", default: 0] += 1
                }
            }
            #expect(pairs.count == 9 && Set(pairs.values) == [n / 3])
            #expect(positions.count == 9 && Set(positions.values) == [n / 3])
        }
        #expect(LatinSquare.number("P07") == 7)
    }

    @Test func susAndTLXScoring() {
        // All neutral answers give 50; the best possible answers give 100.
        #expect(Questionnaires.sus(Array(repeating: 3, count: 10)) == 50)
        #expect(Questionnaires.sus([5, 1, 5, 1, 5, 1, 5, 1, 5, 1]) == 100)
        #expect(Questionnaires.sus([4, 2, 4, 2, 4, 2, 4, 2, 4, 2]) == 75)
        #expect(Questionnaires.sus([3, 3]) == nil)
        #expect(Questionnaires.rawTLX([50, 20, 70, 30, 60, 10]) == 40)
        #expect(Questionnaires.weightedTLX([50, 20, 70, 30, 60, 10], weights: [5, 0, 4, 2, 3, 1]) == (250.0 + 280 + 60 + 180 + 10) / 15)
        #expect(Questionnaires.weightedTLX([50, 20, 70, 30, 60, 10], weights: [1, 1, 1, 1, 1, 1]) == nil)
    }

    @Test func measuresFromTheLog() {
        let t = Date(timeIntervalSince1970: 0)
        func e(_ s: Double, _ source: String, _ kind: String, _ detail: String = "", condition: String = "camera") -> StudyEntry {
            StudyEntry(at: t.addingTimeInterval(s), participant: "P01", condition: condition, source: source, kind: kind, detail: detail)
        }
        let log = [
            e(0, "researcher", "participant-away"),
            e(2.5, "relay", "monitor-on", "camera"),
            e(10, "relay", "update-detected", "action: TEST FAILED [line]"),
            e(11, "relay", "update-detected", "normal: tick [text]"),
            e(14, "researcher", "noticed-update"),
            e(20, "researcher", "participant-returned"),
            e(21, "relay", "monitor-off"),
            e(24, "relay", "recap-dismissed", "visible=3.4s"),
            e(25, "relay", "recap-dismissed", "visible=1.5s stepped-away"),
            e(26, "researcher", "resumed-task"),
            e(30, "relay", "monitor-on", "camera"),
            e(31, "researcher", "false-switch"),
            e(40, "relay", "monitor-on", "button"),
            e(0, "researcher", "noticed-update", condition: "manual"),
        ]
        let rows = StudyMeasures.rows(log)
        #expect(rows.map(\.condition) == ["camera", "manual"])
        let camera = rows[0]
        #expect(camera.timesToNotice == [4])
        #expect(camera.resumptionLags == [6])
        #expect(camera.switchLatencies == [2.5])
        #expect(camera.switches == 2 && camera.falseSwitchRate == 0.5)
        #expect(camera.recapDwell == [3.4, 1.5])
        #expect(rows[1].timesToNotice.isEmpty)
        #expect(StudyMeasures.csv(rows).split(separator: "\n").count == 3)
    }
}

// MARK: - Pipeline hardening (I-26)

@Suite struct PipelineHardeningTests {
    @Test func textReadsStayOnOneLine() {
        // Learned "PHASE 3/5 Building" on one line of a terminal; lines above and below are close.
        let learned = [TextBox(text: "PHASE 3/5 Building", rect: CGRect(x: 0.10, y: 0.500, width: 0.30, height: 0.03))]
        let layout = Layout.learn(fields: [StatusField(label: "Phase", value: "PHASE 3/5 Building")], text: learned)
        #expect(layout.slots.count == 1)
        let later = [
            TextBox(text: "WARNING: 3 deprecation war", rect: CGRect(x: 0.10, y: 0.478, width: 0.30, height: 0.03)),
            TextBox(text: "PHASE 4/5 Running tests", rect: CGRect(x: 0.10, y: 0.500, width: 0.32, height: 0.03)),
            TextBox(text: "PHASE 2/5 done", rect: CGRect(x: 0.10, y: 0.522, width: 0.20, height: 0.03)),
        ]
        #expect(layout.read(later)["phase"] == "PHASE 4/5 Running tests")
    }

    @Test func aSlotWhosePrefixMovedFailsInsteadOfMisreading() {
        let learned = [TextBox(text: "Your alert: armed", rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.03))]
        let layout = Layout.learn(fields: [StatusField(label: "Alert", value: "armed")], text: learned)
        let scrolled = [TextBox(text: "Market closed early today", rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.03))]
        #expect(layout.read(scrolled)["alert"] == .some(nil))
        let changed = [TextBox(text: "Your alert: TRIGGERED", rect: CGRect(x: 0.1, y: 0.2, width: 0.25, height: 0.03))]
        #expect(layout.read(changed)["alert"] == "TRIGGERED")
    }

    @Test func removedAndRenamedFields() {
        func snap(_ f: [(String, String)]) -> Snapshot { Snapshot(headline: "h", fields: f.map { StatusField(label: $0.0, value: $0.1) }, at: at(0)) }
        let cleared = ChangeDetector.updates(previous: snap([("Gate", "B18"), ("Alert", "Gate change")]),
                                             current: snap([("Gate", "B18")]), described: [], at: at(1))
        #expect(cleared.first?.title == "Alert: Gate change → cleared")
        let renamed = ChangeDetector.updates(previous: snap([("Status", "Delayed")]), current: snap([("State", "Delayed")]),
                                             described: [], at: at(1))
        #expect(renamed.isEmpty)
        // A digit change is news on its own: a gate, a score.
        let gate = ChangeDetector.updates(previous: snap([("Gate", "B12")]), current: snap([("Gate", "B18")]), described: [], at: at(1))
        #expect(gate.first?.importance == .important)
    }

    @Test func fieldsThatChangeAllTheTimeStopRaisingAlerts() {
        var s = SnapshotStore(requiredReads: 1)
        _ = s.commitModel(Snapshot(headline: "h", fields: [StatusField(label: "Status", value: "Thinking")], at: at(0)))
        var levels: [Importance] = []
        for (i, v) in ["Running tools", "Thinking", "Running tools", "Waiting for Claude"].enumerated() {
            let r = s.ingestText(["status": v], at: at(Double(i + 1) * 5))
            levels += r.commit?.updates.map(\.importance) ?? []
        }
        #expect(levels.prefix(2).allSatisfy { $0 == .important })
        #expect(levels.suffix(2).allSatisfy { $0 == .normal })
        #expect(s.isVolatile("Status"))
    }

    @Test func modelParaphraseOfAVisibleValueKeepsTheScreenText() {
        var s = SnapshotStore()
        _ = s.commitModel(Snapshot(headline: "h", fields: [StatusField(label: "Job", value: "Failed in 52s")], at: at(0)))
        let c = s.commitModel(Snapshot(headline: "h", fields: [StatusField(label: "Job", value: "Failed in 52 seconds")], at: at(10)),
                              onScreen: ["CI / build-and-test Failed in 52s"])
        #expect(c.current.value(for: "Job") == "Failed in 52s")
        #expect(c.updates.isEmpty)
    }

    @Test func cellsDoNotSpillPastABoundary() {
        // A rect ending exactly on a cell boundary covers only its own cells.
        let r = CGRect(x: 0, y: 0, width: 1.0 / 32, height: 1.0 / 20)
        #expect(FrameTrigger.coverage([r]) * Double(32 * 20) == 1)
    }

    @Test func gateSeesASmallColourChange() {
        var g = ChangeGate(refreshInterval: 120)
        var thumb = [UInt8](repeating: 128, count: 48 * 32)
        g.markSent(thumb, now: at(0))
        thumb[100] = 180  // one status dot
        #expect(g.shouldSend(thumb, now: at(5)))
    }
}

// MARK: - Model output and grounding (I-27)

@Suite struct ModelGroundingTests {
    @Test func cleansCopiedFormatsFromTheAnswer() throws {
        let json = """
        {"headline": "CI workflow run — Status: CI / build-and-test; Job: failed",
         "fields": [{"label": "Status", "value": "Status: DONE", "line": 3}, {"label": "Alert", "value": "none", "line": 0}],
         "events": [{"text": "ERROR: TEST FAILED", "importance": "action"}]}
        """
        let o = try JSONDecoder().decode(ScreenObservation.self, from: Data(json.utf8))
        #expect(o.headline == "CI workflow run")
        #expect(o.fields == [StatusField(label: "Status", value: "DONE")])
        #expect(o.fieldLines == [3])
        #expect(o.events.first?.importance == .action)
    }

    @Test func promptGivesPreviousStateAsJSONAndNumberedScreenText() {
        let prev = Snapshot(headline: "RA 218", fields: [StatusField(label: "Gate", value: "B12")], at: at(0))
        let text = ScreenReading.userText(windowTitle: "SkyPort", previous: prev, recent: [], screen: ["RA 218 Lisbon", "Gate B18"])
        #expect(text.contains(#"{"fields":[{"label":"Gate","value":"B12"}],"headline":"RA 218"}"#))
        #expect(text.contains("2. Gate B18"))
        let recent = ScreenReading.recentLines([(at(0), "[15:46:30] WARNING"), (at(0), "no time")])
        #expect(recent[0] == "[15:46:30] WARNING" && recent[1].hasSuffix("] no time"))
    }

    @Test func labelsStayStableWhenTheModelRenamesAField() {
        var s = SnapshotStore()
        _ = s.commitModel(Snapshot(headline: "h", fields: [StatusField(label: "Status", value: "Delayed")], at: at(0)))
        let c = s.commitModel(Snapshot(headline: "h", fields: [StatusField(label: "State", value: "Delayed")], at: at(10)))
        #expect(c.current.fields.map(\.label) == ["Status"])
        #expect(c.updates.isEmpty)
    }

    @Test func theModelsLineHintPicksTheRightCopy() {
        // "On time" appears on two rows; the model said line 2 (the followed flight).
        let rows = [
            TextBox(text: "UA 1123 On time", rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.03)),
            TextBox(text: "RA 218 On time", rect: CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.03)),
        ]
        let screen = ScreenTextLog.lines(rows)
        let layout = Layout.learn(fields: [StatusField(label: "Status", value: "On time")], text: rows,
                                  hints: ["status": screen[1].rect])
        #expect(layout.slots["status"].map { abs($0.box.midY - 0.415) < 0.02 } == true)
    }
}

// MARK: - Abstract fidelity: pre-roll, switch causes, headline changes (I-27, I-28)

@Suite struct PreRollAndSwitchTests {
    @Test func standbyKeepsThirtySecondsAndStartRecoversThem() {
        var t = Timeline()
        for s in stride(from: 0.0, through: 100, by: 10) {
            t.record(RelayUpdate(at: at(s), title: "u\(Int(s))"), now: at(s))
        }
        // In standby only the last 30 s are kept.
        #expect(t.updates.map(\.title) == ["u70", "u80", "u90", "u100"])
        t.startTracking(at: at(105))
        #expect(t.updates.allSatisfy { $0.beforeTracking == true })
        t.record(RelayUpdate(at: at(200), title: "later"), now: at(200))
        #expect(t.updates.map(\.title) == ["u80", "u90", "u100", "later"] && t.updates.last?.beforeTracking == nil)
    }

    @Test func barShowsStandbyCountdownAndTimeAway() {
        let standby = ControlBarState.build(.init(windowTitle: "SkyPort", appName: "Chrome", watchingSince: at(0),
                                                  hasSnapshot: true, changes: 3), now: at(10))
        #expect(standby.status == .standby && standby.statusTitle == "Standby" && !standby.tracking)
        #expect(standby.statusDetail == "Last 30 s kept · 3 changes")
        let leaving = ControlBarState.build(.init(windowTitle: "SkyPort", trackingStartedAt: at(0), leaveIn: 2.2,
                                                  mode: .camera, cameraFacing: false, hasSnapshot: true), now: at(10))
        #expect(leaving.statusDetail == "Switching in 3 s…")
        let away = ControlBarState.build(.init(windowTitle: "SkyPort", trackingStartedAt: at(0), away: true, awayAt: at(600),
                                               hasSnapshot: true), now: at(725))
        #expect(away.statusTitle == "Away · 02:05")
    }

    @Test func cameraWaitsBeforeLeavingAndSaysWhy() {
        var a = Attention(mode: .camera)
        _ = a.signal(present: false, now: at(0))
        #expect(a.pendingLeave(now: at(1)) == 2)
        #expect(a.signal(present: false, now: at(3)) == .leftScreen(at: at(3)))
        #expect(a.pendingLeave(now: at(4)) == nil)
        #expect(SwitchCause.camera.reason.contains("camera"))
    }

    @Test func headlineOnlyChangesAndNegationsAreRatedCorrectly() {
        func snap(_ h: String, _ f: [(String, String)] = []) -> Snapshot {
            Snapshot(headline: h, fields: f.map { StatusField(label: $0.0, value: $0.1) }, at: at(0))
        }
        // From the baseline readings (I-27): the gate lived only in the headline.
        let gate = ChangeDetector.updates(previous: snap("RA 218 · Gate B12 · On time"), current: snap("RA 218 · Gate B18 · Gate change"),
                                          described: [], at: at(1))
        #expect(gate.first?.importance == .important)
        // "not triggered" → "Alert triggered" is the alert firing, not already fired.
        let fired = ChangeDetector.updates(previous: snap("ACME · $182.40 · not triggered"), current: snap("ACME · $185.20 · Alert triggered"),
                                           described: [], at: at(1))
        #expect(fired.first?.importance == .action)
        #expect(ChangeDetector.importance(label: "Alert", value: "above $185 • not triggered") == .important)
        #expect(ChangeDetector.importance(label: "Note", value: "not triggered") == .normal)
    }
}

// MARK: - Live-run findings (I-30)

@Suite struct LiveRunTests {
    @Test func twoFieldsWithTheSameLabelDoNotChangeOnEveryReading() throws {
        // From the 00:33 live run: two "status" fields raised the same needs-action
        // update (and notification) on every reading.
        let json = """
        {"headline": "TASK COMPLETE", "fields": [{"label": "status", "value": "TASK COMPLETE"},
         {"label": "tests", "value": "248/248"}, {"label": "status", "value": "DONE - waiting for your review"}]}
        """
        let o = try JSONDecoder().decode(ScreenObservation.self, from: Data(json.utf8))
        #expect(o.fields.map(\.label) == ["status", "tests", "status 2"])
        var s = SnapshotStore()
        _ = s.commitModel(o.snapshot(at: at(0)))
        #expect(s.commitModel(o.snapshot(at: at(30))).updates.isEmpty)
        // Old snapshots saved with duplicate labels compare the same way.
        let dup = Snapshot(headline: "h", fields: [StatusField(label: "status", value: "A"), StatusField(label: "status", value: "B")], at: at(0))
        #expect(ChangeDetector.updates(previous: dup, current: dup, described: [], at: at(1)).isEmpty)
    }

    @Test func stopCanBeUndoneAndSaysSo() {
        let s = ControlBarState.build(.init(windowTitle: "T", trackingStartedAt: at(0), watchingSince: at(0), stopIn: 3.2,
                                            hasSnapshot: true), now: at(60))
        #expect(s.stopping)
        #expect(s.statusDetail == "Saving in 4 s…")
        let standby = ControlBarState.build(.init(windowTitle: "T", watchingSince: at(0), stopIn: 1, hasSnapshot: true), now: at(5))
        #expect(standby.statusDetail == "Stopping in 1 s…")
    }
}

@Suite struct AnchoredLineTests {
    private func box(_ text: String, y: Double) -> TextBox {
        TextBox(text: text, rect: CGRect(x: 0.05, y: y, width: 0.5, height: 0.03))
    }

    @Test func aNewLineStartingLikeAnImportantFactIsReportedAtOnce() throws {
        // From the 00:44 visible run: "PHASE 2/5 …" printed on a new line waited 29 s for the model.
        #expect(ScreenTextLog.anchor("PHASE 1/5 Scanning repository") == "phase")
        #expect(ScreenTextLog.anchor("[20:44:13] PHASE 1/5 Scanning") == "phase")
        #expect(ScreenTextLog.anchor("RUNNING") == nil)
        #expect(ScreenTextLog.anchor("the build") == nil)
        var log = ScreenTextLog()
        _ = log.ingest([box("[20:44:13] PHASE 1/5 Scanning repository", y: 0.1)], at: at(0))
        log.closeBaseline()
        log.anchors = ["phase"]
        let ingested = log.ingest([box("[20:44:13] PHASE 1/5 Scanning repository", y: 0.1),
                                   box("[20:44:51] PHASE 2/5 Rewriting concurrency annotations", y: 0.15)], at: at(38))
        let entry = try #require(ingested)
        let updates = log.updates(for: entry)
        #expect(updates.first?.title == "PHASE 2/5 Rewriting concurrency annotations")
        #expect(updates.first?.importance == .important)
        // The model's field value for the same line, moments later, is not reported again.
        let again = log.announce("PHASE 2/5 Rewriting concurrency annotations", at: at(50))
        #expect(!again)
        // …but the same text much later is news again.
        let later = log.announce("PHASE 2/5 Rewriting concurrency annotations", at: at(400))
        #expect(later)
    }
}

@Suite struct TitleBarTests {
    @Test func theTitleBarIsNotRead() {
        // From run 4: the model took "auto_run.sh" and "120x30" from Terminal's title bar as facts.
        let title = "saiprathek — RelaySim4 — sleep ◂ auto_run.sh — 120×30"
        let boxes = [
            TextBox(text: "saiprathek — RelaySim4 — bash ◂ auto_run.sh — 120×30", rect: CGRect(x: 0.2, y: 0.01, width: 0.6, height: 0.03)),
            TextBox(text: "TASK: Migrate payments-service", rect: CGRect(x: 0.02, y: 0.08, width: 0.5, height: 0.03)),
            TextBox(text: "Status: RUNNING", rect: CGRect(x: 0.02, y: 0.02, width: 0.3, height: 0.03)),
        ]
        let kept = ScreenTextLog.withoutTitleBar(boxes, title: title, band: 0.056).map(\.text)
        #expect(kept == ["TASK: Migrate payments-service", "Status: RUNNING"])
    }
}

@Suite struct ScenarioMeasureTests {
    let t = Date(timeIntervalSince1970: 0)
    func e(_ s: Double, _ source: String, _ kind: String, _ detail: String = "", condition: String = "baseline") -> StudyEntry {
        StudyEntry(at: t.addingTimeInterval(s), participant: "P02", condition: condition, source: source, kind: kind, detail: detail)
    }

    @Test func timeToNoticeIsAnchoredToTheDashboardsKeyEvents() {
        // Baseline: no Relay views, but the dashboard still reports its key events.
        let log = [
            e(0, "scenario", "scenario-start"),
            e(20, "scenario", "scenario-event", #"{"field":"Status","value":"Delayed"}"#),
            e(40, "scenario", "scenario-event", #"{"field":"Gate","value":"B18"}"#),
            e(52, "researcher", "noticed-update"),
            e(60, "scenario", "scenario-event", #"{"field":"Status","value":"Boarding"}"#),
            e(200, "researcher", "noticed-update"),
            e(210, "scenario", "scenario-event", #"{"field":"Status","value":"Departed"}"#),
            e(215, "scenario", "scenario-end"),
        ]
        let row = StudyMeasures.rows(log)[0]
        #expect(row.timesToNotice == [32, 140])
        #expect(row.scenarioEvents == 4)
        #expect(row.hits == 2)            // 20 s and 40 s events noticed at 52; 60 s event noticed too late
        #expect(row.missRate == 0.5)
        #expect(row.detectionRate == 0)   // Relay reported nothing in the baseline
        #expect(row.precision == nil)     // …so precision is empty, not 0
        #expect(row.falseSwitchRate == nil)
        #expect(StudyMeasures.probeAnswer(log) == ["Status: Departed"])
    }

    @Test func detectionRateLatencyAndPrecision() {
        let log = [
            e(0, "scenario", "scenario-start", condition: "manual"),
            e(20, "scenario", "scenario-event", #"{"field":"Gate","value":"B18"}"#, condition: "manual"),
            e(21.5, "relay", "update-detected", "important: Gate: B12 → B18 [text]", condition: "manual"),
            e(30, "relay", "update-detected", "important: Weather: rain [model]", condition: "manual"),  // noise: not a detection
            e(40, "scenario", "scenario-event", #"{"field":"Status","value":"Boarding"}"#, condition: "manual"),
            e(41, "relay", "update-detected", "important: Gate: B12 → B18 [model]", condition: "manual"),  // old news, not Boarding
            e(75, "relay", "update-detected", "action: Boarding [model]", condition: "manual"),        // 35 s late: missed
            e(80, "scenario", "scenario-end", condition: "manual"),
            e(81, "researcher", "probe-score", "partial", condition: "manual"),
            e(82, "researcher", "probe-score", "correct", condition: "manual"),
        ]
        let row = StudyMeasures.rows(log)[0]
        #expect(row.detectionLatencies == [1.5])
        #expect(row.detectionRate == 0.5)
        #expect(row.reports == 4 && row.matchedReports == 2)
        #expect(row.probeAccuracy == 0.75)
        let header = StudyMeasures.csv([row]).split(separator: "\n")[0]
        #expect(header.contains("detection_rate") && header.contains("probe_accuracy"))
    }

    @Test func cameraMissesAndSwitchLatencyUseCameraSwitchesOnly() {
        let log = [
            e(0, "researcher", "participant-away", condition: "camera"),
            e(1, "relay", "monitor-on", "hotkey", condition: "camera"),
            e(10, "researcher", "participant-returned", condition: "camera"),
            e(20, "researcher", "participant-away", condition: "camera"),
            e(22, "relay", "monitor-on", "camera", condition: "camera"),
            e(30, "researcher", "participant-returned", condition: "camera"),
        ]
        let row = StudyMeasures.rows(log)[0]
        #expect(row.switchLatencies == [2])
        #expect(row.switches == 1)
        #expect(row.cameraMisses == 1)
    }
}

@Suite struct RowShiftTests {
    @Test func aValueAloneInItsBoxIsNotReadFromAnotherRowAfterThePageMoves() {
        // From the flights run: a notice pushed the board down one row and the status
        // slot read the next flight's "Departed".
        func row(_ y: Double, _ time: String, _ flight: String, _ status: String) -> [TextBox] {
            [TextBox(text: time, rect: CGRect(x: 0.05, y: y, width: 0.05, height: 0.02)),
             TextBox(text: flight, rect: CGRect(x: 0.15, y: y, width: 0.08, height: 0.02)),
             TextBox(text: status, rect: CGRect(x: 0.6, y: y, width: 0.08, height: 0.02))]
        }
        let before = row(0.40, "18:35", "UA 902", "Boarding") + row(0.43, "18:40", "RA 218", "On time") + row(0.46, "18:45", "DL 1788", "Departed")
        let layout = Layout.learn(fields: [StatusField(label: "Status", value: "On time")], text: before,
                                  hints: ["status": CGRect(x: 0.6, y: 0.43, width: 0.08, height: 0.02)])
        #expect(layout.slots["status"]?.neighbours == ["1840", "ua902"] || layout.slots["status"]?.neighbours == ["1840", "ra218"])
        // Same place, same row: read.
        #expect(layout.read(row(0.43, "18:40", "RA 218", "Delayed"))["status"] == .some("Delayed"))
        // The board moved down a row: the slot now covers the 18:35 row, so no value.
        let shifted = row(0.43, "18:35", "UA 902", "Departed") + row(0.46, "18:40", "RA 218", "On time")
        #expect(layout.read(shifted)["status"] == .some(nil))
    }
}

@Suite struct DecoyRowTests {
    @Test func aLoneStatusWordInAnotherRowIsNotAnAlert() throws {
        // From the flights rerun: another flight's "Boarding" raised an alert, and the
        // followed flight's real "Boarding" 9 s later was then taken for a repeat.
        var log = ScreenTextLog()
        _ = log.ingest([TextBox(text: "On time", rect: CGRect(x: 0.6, y: 0.43, width: 0.08, height: 0.02))], at: at(0))
        log.closeBaseline()
        log.focusRegions = [CGRect(x: 0.55, y: 0.42, width: 0.2, height: 0.04)]
        let decoy = log.ingest([TextBox(text: "On time", rect: CGRect(x: 0.6, y: 0.43, width: 0.08, height: 0.02)),
                                TextBox(text: "Boarding", rect: CGRect(x: 0.6, y: 0.37, width: 0.08, height: 0.02))], at: at(10))
        let decoyUpdates = log.updates(for: try #require(decoy))
        #expect(decoyUpdates.isEmpty)
        let real = log.ingest([TextBox(text: "Boarding", rect: CGRect(x: 0.6, y: 0.37, width: 0.08, height: 0.02)),
                               TextBox(text: "Boarding", rect: CGRect(x: 0.6, y: 0.43, width: 0.08, height: 0.02))], at: at(19))
        let realUpdates = log.updates(for: try #require(real))
        #expect(realUpdates.first?.title == "Boarding")
        #expect(realUpdates.first?.importance == .action)
    }
}

@Suite struct MilestoneTests {
    @Test func aTickingFieldThatReachesAMilestoneIsImportant() {
        // From the sports run: the minute ticked (volatile), then became "Half time".
        var s = SnapshotStore()
        func read(_ t: Double, _ minute: String) -> SnapshotStore.Commit {
            s.commitModel(Snapshot(headline: "Northside 1-0 Riverside", fields: [StatusField(label: "Time", value: minute)], at: at(t)))
        }
        _ = read(0, "24'"); _ = read(5, "25'"); _ = read(10, "26'"); _ = read(15, "27'")
        #expect(read(20, "Half time").updates.first?.importance == .important)
        #expect(ChangeDetector.importance(label: "Note", value: "Full time") == .important)
        #expect(ChangeDetector.importance(label: "Note", value: "not delayed") == .normal)
    }
}
