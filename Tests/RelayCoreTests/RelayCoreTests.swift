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
    func boxes(_ lines: [String]) -> [TextBox] {
        lines.enumerated().map { TextBox(text: $0.element, rect: CGRect(x: 0, y: Double($0.offset) * 0.05, width: 0.5, height: 0.04)) }
    }

    @Test func logsLinesThatAppearAndLeave() {
        var log = ScreenTextLog()
        _ = log.ingest(boxes(["PHASE 4/5 Tests: 96/248 passed"]), at: at(0))
        let entry = log.ingest(boxes(["PHASE 4/5 Tests: 96/248 passed", "ERROR: TEST FAILED RefundTests"]), at: at(1))
        let announced = entry.map { log.updates(for: $0).count }
        #expect(announced == 1)
        #expect(entry?.added == ["ERROR: TEST FAILED RefundTests"])
        #expect(log.ingest(boxes(["PHASE 4/5 Tests: 96/248 passed", "ERROR: TEST FAILED RefundTests"]), at: at(2)) == nil)
        let gone = log.ingest(boxes(["Fixing: rounding mode"]), at: at(3))
        #expect(gone?.removed.count == 2)
    }

    /// A line shown only briefly still reaches the model and is reported once.
    @Test func briefLinesReachTheModelAndAreReportedOnce() throws {
        var log = ScreenTextLog()
        _ = log.ingest(boxes(["Building"]), at: at(0))
        let first = log.ingest(boxes(["Building", "WARNING: 3 deprecations"]), at: at(1))
        let warning = try #require(first)
        #expect(log.updates(for: warning).map(\.importance) == [.important])
        _ = log.ingest(boxes(["Build succeeded"]), at: at(2))
        let second = log.ingest(boxes(["Build succeeded", "WARNING: 3 deprecations"]), at: at(3))
        let again = try #require(second)
        #expect(log.updates(for: again).isEmpty)
        #expect(log.unreadLines().map(\.line) == ["Building", "WARNING: 3 deprecations", "Build succeeded", "WARNING: 3 deprecations"])
        log.markRead(through: at(2))
        #expect(log.unreadLines().map(\.line) == ["WARNING: 3 deprecations"])
    }

    /// From run 4: text already on screen is not news, and a misread timestamp is the same line.
    @Test func ignoresStartingTextAndMisreadRepeats() {
        var log = ScreenTextLog()
        func announce(_ line: String, _ t: TimeInterval) -> Int {
            guard let entry = log.ingest(boxes([line]), at: at(t)) else { return -1 }
            return log.updates(for: entry).count
        }
        #expect(announce("[15:34:34] TASK COMPLETE", 0) == 0)
        #expect(announce("[15:48:10] ERROR: TEST FAILED Refund", 1) == 1)
        #expect(announce("[15:48:101 ERROR: TEST FAILED Refund", 50) == 0)
        #expect(announce("[15:58:10] ERROR: TEST FAILED Refund", 200) == 1)
    }

    @Test func keepsImportantLinesWhenThereAreTooMany() {
        var log = ScreenTextLog()
        _ = log.ingest(boxes((0..<50).map { "tick \($0)" } + ["TEST FAILED x"]), at: at(0))
        let lines = log.unreadLines(limit: 5).map(\.line)
        #expect(lines.count == 5 && lines.contains("TEST FAILED x"))
    }

    @Test func promptListsRecentLines() {
        let text = ScreenReading.userText(windowTitle: "Claude", previous: nil, recent: ["[15:32:54] ERROR: TEST FAILED"])
        #expect(text.contains("ERROR: TEST FAILED"))
        #expect(!ScreenReading.userText(windowTitle: "Claude", previous: nil).contains("appeared"))
    }
}

@Suite struct AlertPolicyTests {
    let away = AlertContext(monitoring: false, watchingWindow: false)

    func update(_ title: String, _ importance: Importance, field: String? = nil, _ t: TimeInterval = 0) -> RelayUpdate {
        RelayUpdate(at: at(t), title: title, importance: importance, field: field)
    }

    @Test func actionBannersAndImportantToastsWhileWorkingElsewhere() {
        var p = AlertPolicy()
        let gate = p.consider(update("Gate changed to B12", .action, field: "Gate"), context: away, now: at(0))
        #expect(gate == AlertDecision(style: .banner, sound: true, coalesced: false))
        let delay = p.consider(update("Delayed 20 min", .important, field: "Status"), context: away, now: at(10))
        #expect(delay == AlertDecision(style: .toast, sound: false, coalesced: false))
        #expect(p.consider(update("Price 184.10", .normal), context: away, now: at(20)) == nil)
        #expect(p.unseen == 3 && p.unseenTop == .action)
    }

    @Test func quietWhileLookingAtTheWindow() {
        var p = AlertPolicy()
        let looking = AlertContext(monitoring: false, watchingWindow: true)
        #expect(p.consider(update("Gate changed", .action), context: looking, now: at(0)) == nil)
        #expect(p.unseen == 0)
    }

    @Test func largeViewFlashesWithSound() {
        var p = AlertPolicy()
        let monitoring = AlertContext(monitoring: true, watchingWindow: false)
        let d = p.consider(update("Red card", .important), context: monitoring, now: at(0))
        #expect(d == AlertDecision(style: .inView, sound: true, coalesced: false))
        #expect(p.unseen == 0)
    }

    @Test func thresholdAndOff() {
        var p = AlertPolicy(threshold: .action)
        #expect(p.consider(update("Delayed", .important), context: away, now: at(0)) == nil)
        #expect(p.consider(update("Cancelled", .action), context: away, now: at(1))?.style == .banner)
        p.threshold = .off
        #expect(p.consider(update("Boarding", .action), context: away, now: at(30)) == nil)
        #expect(p.unseen == 3)
    }

    /// From LOG I-30: duplicate labels re-raised one needs-action change 8 times in 3 minutes.
    @Test func sameChangeAlertsOncePerMinute() {
        var p = AlertPolicy()
        let gate = update("Gate changed to B12", .action, field: "Gate")
        #expect(p.consider(gate, context: away, now: at(0)) != nil)
        #expect(p.consider(gate, context: away, now: at(20)) == nil)
        #expect(p.consider(gate, context: away, now: at(70)) != nil)
    }

    @Test func burstJoinsTheShowingAlert() {
        var p = AlertPolicy()
        _ = p.consider(update("Half time", .important), context: away, now: at(0))
        let second = p.consider(update("Red card", .action), context: away, now: at(2))
        #expect(second == AlertDecision(style: .banner, sound: false, coalesced: true))
        #expect(p.consider(update("Goal", .important), context: away, now: at(10))?.coalesced == false)
    }

    @Test func seenClearsTheBadge() {
        var p = AlertPolicy()
        _ = p.consider(update("Delayed", .important), context: away, now: at(0))
        p.markSeen()
        #expect(p.unseen == 0 && p.unseenTop == nil)
    }
}

@Suite struct ThresholdTests {
    func snap(_ price: String, _ change: String = "-2.38%") -> Snapshot {
        Snapshot(headline: "Bitcoin", fields: [StatusField(label: "Change", value: change),
                                               StatusField(label: "Price", value: price)], at: at(0))
    }

    @Test func parsesFocus() {
        #expect(Threshold.parse("Bitcoin above $44,250") == Threshold(direction: .above, value: 44250))
        #expect(Threshold.parse("NVDA below 120.5") == Threshold(direction: .below, value: 120.5))
        #expect(Threshold.parse("ACME crossing $185")?.direction == .crossing)
        #expect(Threshold.parse("Flight RA 218") == nil)
    }

    @Test func numbersSkipPercentages() {
        #expect(Threshold.number(in: "44,199.56 USD") == 44199.56)
        #expect(Threshold.number(in: "-2.38%") == nil)
    }

    @Test func crossingRaisesOneActionChange() throws {
        let t = try #require(Threshold.parse("Bitcoin above $44,250"))
        #expect(t.check(previous: snap("44,199.56"), current: snap("44,230.00"), at: at(1)) == nil)
        let hit = try #require(t.check(previous: snap("44,230.00"), current: snap("44,262.10"), at: at(2)))
        #expect(hit.importance == .action && hit.title == "Price rose above 44,250")
        #expect(t.check(previous: snap("44,262.10"), current: snap("44,300.00"), at: at(3)) == nil)
        #expect(t.check(previous: nil, current: snap("44,300.00"), at: at(3)) == nil)
    }

    @Test func belowAndCrossing() throws {
        let below = try #require(Threshold.parse("below 44,000"))
        #expect(below.check(previous: snap("44,010"), current: snap("43,990"), at: at(1)) != nil)
        let cross = try #require(Threshold.parse("crossing 44,000"))
        #expect(cross.check(previous: snap("43,990"), current: snap("44,010"), at: at(1)) != nil)
    }
}

@Suite struct FocusFilterTests {
    @Test func otherFlightsBoardingBecomeRoutine() {
        let other = RelayUpdate(at: at(0), title: "22:41:07 AA 1604 to Charlotte CLT: boarding.", importance: .action)
        let mine = RelayUpdate(at: at(0), title: "22:44:10 RA 218 boarding at gate B18", importance: .action)
        #expect(FocusFilter.applies(other, focus: "Flight RA 218").importance == .normal)
        #expect(FocusFilter.applies(mine, focus: "Flight RA 218").importance == .action)
        #expect(FocusFilter.applies(other, focus: "").importance == .action)
        #expect(FocusFilter.keys("ACME above $185") == ["185"])
        let status = RelayUpdate(at: at(0), title: "Boarding", importance: .action)
        #expect(FocusFilter.applies(status, focus: "Flight RA 218").importance == .action)
        let log = RelayUpdate(at: at(0), title: "[15:48:10] ERROR: TEST FAILED Refund", importance: .action)
        #expect(FocusFilter.applies(log, focus: "Flight RA 218").importance == .action)
    }
}

@Suite struct NegationTests {
    /// From the demo run: the model's headline "Alert not triggered" was rated needs action.
    @Test func notTriggeredIsNotAction() {
        #expect(ChangeDetector.importance(label: "Alert", value: "above $185.00 · not triggered") == .important)
        #expect(ChangeDetector.importance(label: "Alert", value: "TRIGGERED — crossed above") == .action)
    }
}

@Suite struct HeadlineNegationTests {
    @Test func headlineNotTriggeredIsNotAction() {
        let before = Snapshot(headline: "ACME · $185.20 · Alert triggered earlier, now below", fields: [], at: at(0))
        let after = Snapshot(headline: "ACME · $184.70 · Alert not triggered", fields: [], at: at(1))
        let ups = ChangeDetector.updates(previous: before, current: after, described: [], at: at(1))
        #expect(!ups.contains { $0.importance == .action })
    }
}
