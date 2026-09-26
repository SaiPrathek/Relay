import AppKit
import RelayCore
import RelayUI
import SwiftUI

/// Every screen and state that relay-render draws.
@MainActor
enum Screens {
    static func all(_ renders: inout Renders) {
        monitorAndRecap(&renders)
        bar(&renders)
        studyAndSummary(&renders)
    }

    static func monitorAndRecap(_ renders: inout Renders) {

    for fixture in Fixture.all {
        for scheme in Offscreen.Scheme.allCases {
            renders.add("monitor-\(fixture.name)-\(scheme.rawValue)", scheme: scheme, size: CGSize(width: 1100, height: 760),
                        MonitorScreen(state: fixture.monitorState(), onReturn: {}, onBookmark: { _ in }))
            renders.add("recap-\(fixture.name)-\(scheme.rawValue)", scheme: scheme,
                        RecapCard(state: RecapState.build(fixture.recap, bookmarked: fixture.bookmarked, format: Fixture.format),
                                  showEarlier: .constant(false), onBookmark: { _ in }, onDismiss: {})
                            .background(Color(nsColor: .windowBackgroundColor)))
        }
    }
    let task = Fixture.claudeTask
    renders.add("monitor-stale-light", scheme: .light, size: CGSize(width: 1100, height: 760),
                MonitorScreen(state: Fixture.flights.monitorState(problem: "Ollama is not running."), onReturn: {}, onBookmark: { _ in }))
    renders.add("monitor-filtered-light", scheme: .light, size: CGSize(width: 1100, height: 760),
                MonitorScreen(state: Fixture.markets.monitorState(minImportance: .action), onReturn: {}, onBookmark: { _ in }))
    for scheme in Offscreen.Scheme.allCases {
        for (name, problem) in [("checking", String??.none), ("ready", .some(nil)), ("problem", .some("Ollama is not running. Open the Ollama app, or switch to Claude in Settings."))] {
            renders.add("onboarding-\(name)-\(scheme.rawValue)", scheme: scheme,
                        OnboardingCard(readingProblem: problem, onOpenSettings: {}, onDone: {}))
        }
    }
    renders.add("monitor-camera-switch-light", scheme: .light, size: CGSize(width: 1100, height: 760),
                MonitorScreen(state: Fixture.flights.monitorState(cause: .camera), onReturn: {}, onBookmark: { _ in }))
    renders.add("monitor-claude-task-room-light", scheme: .light, size: CGSize(width: 1400, height: 900),
                MonitorScreen(state: task.monitorState(distance: .room), onReturn: {}, onBookmark: { _ in }))
    renders.add("monitor-claude-task-large-light", scheme: .light, size: CGSize(width: 1100, height: 760),
                MonitorScreen(state: task.monitorState(), onReturn: {}, onBookmark: { _ in }).environment(\.textScale, 1.3))

    }

    static func bar(_ renders: inout Renders) {
    // Control bar states.
    func barView(_ input: ControlBarState.Input, editing text: String? = nil, lines: [String] = []) -> some View {
        var input = input
        input.editingFocus = text != nil
        let state = ControlBarState.build(input, now: Fixture.t0.addingTimeInterval(754))
        return ControlBar(state: state, actions: ControlBarActions()) { GripDots() } focusField: {
            FocusField(text: .constant(text ?? ""), suggestions: SuggestionEngine(lines: lines).suggest(for: text ?? ""),
                       onAccept: { _ in }, onSave: {}, onCancel: {})
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
    let watching = ControlBarState.Input(windowTitle: "SkyPort · Departures", appName: "Google Chrome",
                                         bundleID: "com.google.Chrome", trackingStartedAt: Fixture.t0,
                                         hasSnapshot: true, changes: 7, focus: "Flight RA 218")
    var away = watching
    away.away = true
    var problem = watching
    problem.problem = .init(message: "Ollama is not running. Open the Ollama app, or switch to Claude in Settings.", fixLabel: "Open Settings")
    let board = ["RA 218 Lisbon Gate B18 Boarding", "RA 305 Porto Gate C2 On time", "TP 1352 Madrid Gate A4 Delayed"]
    for scheme in Offscreen.Scheme.allCases {
        renders.add("bar-idle-\(scheme.rawValue)", scheme: scheme, barView(.init()))
        renders.add("bar-recording-\(scheme.rawValue)", scheme: scheme, barView(watching))
        renders.add("bar-away-\(scheme.rawValue)", scheme: scheme, barView(away))
        renders.add("bar-problem-\(scheme.rawValue)", scheme: scheme, barView(problem))
        renders.add("bar-focus-\(scheme.rawValue)", scheme: scheme, barView(watching, editing: "RA", lines: board))
        var standby = watching
        standby.trackingStartedAt = nil
        standby.watchingSince = Fixture.t0
        renders.add("bar-standby-\(scheme.rawValue)", scheme: scheme, barView(standby))
        var camera = watching
        camera.mode = .camera
        camera.cameraOn = true
        camera.cameraFacing = false
        camera.leaveIn = 1.4
        renders.add("bar-camera-leaving-\(scheme.rawValue)", scheme: scheme, barView(camera))
        var paused = camera
        paused.leaveIn = nil
        paused.held = true
        renders.add("bar-camera-paused-\(scheme.rawValue)", scheme: scheme, barView(paused))
    }

    }

    static func studyAndSummary(_ renders: inout Renders) {
    // Study console and session summary.
    let t = Fixture.t0
    let studyLog = [
        StudyEntry(at: t.addingTimeInterval(95), participant: "P04", condition: "camera", source: "researcher", kind: "noticed-update", detail: ""),
        StudyEntry(at: t.addingTimeInterval(91), participant: "P04", condition: "camera", source: "relay", kind: "update-detected", detail: "action: ERROR: TEST FAILED [line]"),
        StudyEntry(at: t.addingTimeInterval(62), participant: "P04", condition: "camera", source: "relay", kind: "monitor-on", detail: "camera"),
        StudyEntry(at: t.addingTimeInterval(60), participant: "P04", condition: "camera", source: "researcher", kind: "participant-away", detail: ""),
    ]
    let trial = KeystrokeTracker.Summary(text: "gate B18 now boarding", keystrokes: 19, suggestionsAccepted: 1, seconds: 5.2,
                                         wpm: 46.2, kspc: 0.90, errorRate: 0)
    for section in 0..<4 {
        let state = StudyState.build(participant: "P04", condition: "camera", conditions: ["baseline", "manual", "camera"],
                                     variants: ["A", "B", "C"], entries: studyLog, susAnswers: [4, 2, 5, 1, 4, 2, 5, 1, 4, 2],
                                     tlxRatings: [45, 10, 60, 25, 40, 20], phraseIndex: 1, lastTrial: trial, error: nil, format: Fixture.format)
        let bindings = StudyBindings(participant: .constant("P04"), condition: .constant("camera"), section: .constant(section),
                                     answer: .constant(""), sus: .constant([4, 2, 5, 1, 4, 2, 5, 1, 4, 2]),
                                     tlx: .constant([45, 10, 60, 25, 40, 20]), typed: .constant("gate B18 now boa"))
        let name = ["session", "text-entry", "sus", "tlx"][section]
        renders.add("study-\(name)-light", scheme: .light,
                    StudyScreen(state: state, conditions: ["baseline", "manual", "camera"], bindings: bindings, actions: StudyActions()))
    }
    let flights = Fixture.flights
    for scheme in Offscreen.Scheme.allCases {
        renders.add("summary-flights-\(scheme.rawValue)", scheme: scheme,
                    SummaryScreen(state: SummaryState.build(window: "SkyPort · Departures", app: "Google Chrome", duration: 262,
                                                            updates: flights.timeline.updates, bookmarks: flights.bookmarked,
                                                            format: Fixture.format),
                                  onBookmark: { _ in }, openHistory: {}, done: {}) { Menu("Export…") {}.fixedSize() })
    }

    }

}
