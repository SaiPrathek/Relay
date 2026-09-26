import AppKit
import RelayCore
import RelayUI
import SwiftUI

// Renders Relay's screens offscreen to PNGs from fixtures. Nothing is shown on screen,
// the app is never launched and no screen capture is used.
let args = CommandLine.arguments
let out = URL(fileURLWithPath: args.firstIndex(of: "--out").map { args[$0 + 1] } ?? "build/renders", isDirectory: true)

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var renders = Renders(out: out)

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
    renders.add("monitor-claude-task-room-light", scheme: .light, size: CGSize(width: 1400, height: 900),
                MonitorScreen(state: task.monitorState(distance: .room), onReturn: {}, onBookmark: { _ in }))
    renders.add("monitor-claude-task-large-light", scheme: .light, size: CGSize(width: 1100, height: 760),
                MonitorScreen(state: task.monitorState(), onReturn: {}, onBookmark: { _ in }).environment(\.textScale, 1.3))

    // Control bar states.
    func bar(_ input: ControlBarState.Input, editing text: String? = nil, lines: [String] = []) -> some View {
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
        renders.add("bar-idle-\(scheme.rawValue)", scheme: scheme, bar(.init()))
        renders.add("bar-recording-\(scheme.rawValue)", scheme: scheme, bar(watching))
        renders.add("bar-away-\(scheme.rawValue)", scheme: scheme, bar(away))
        renders.add("bar-problem-\(scheme.rawValue)", scheme: scheme, bar(problem))
        renders.add("bar-focus-\(scheme.rawValue)", scheme: scheme, bar(watching, editing: "RA", lines: board))
    }

    renders.finish()
    let fitts = Reports.fitts(renders.frames, sizes: renders.sizes)
    try? fitts.csv.write(to: out.appendingPathComponent("fitts.csv"), atomically: true, encoding: .utf8)
    try? Reports.hick().write(to: out.appendingPathComponent("hick.md"), atomically: true, encoding: .utf8)
    try? Reports.klm().write(to: out.appendingPathComponent("klm.md"), atomically: true, encoding: .utf8)
    for row in fitts.rows where row.tooSmall { print("Fitts: \(row.screen) \(row.target) is \(Int(row.width)) pt wide, below \(Int(Theme.minTarget))") }
    print("\(renders.written.count) renders in \(out.path); visible windows: \(app.windows.filter(\.isVisible).count)")
}
