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
    Screens.all(&renders)

    // Figures: colour-vision checks and the Gestalt overlay.
    var extra: [String] = []
    for name in ["monitor-claude-task-light", "recap-claude-task-light", "summary-flights-light", "bar-focus-light"] {
        extra += Figures.colourVision(name, in: out)
    }
    let task = Fixture.claudeTask
    if let frames = renders.frames["monitor-claude-task-light"] {
        renders.add("figure-gestalt", scheme: .light, size: CGSize(width: 1100, height: 760),
                    MonitorScreen(state: task.monitorState(), onReturn: {}, onBookmark: { _ in })
                        .overlay(Figures.GestaltOverlay(frames: frames)))
    }
    Figures.contactSheet(renders.written + extra, in: out)
    let problems = Figures.check(renders.written + extra, in: out)
    renders.finish()
    let fitts = Reports.fitts(renders.frames, sizes: renders.sizes)
    try? fitts.csv.write(to: out.appendingPathComponent("fitts.csv"), atomically: true, encoding: .utf8)
    try? Reports.hick().write(to: out.appendingPathComponent("hick.md"), atomically: true, encoding: .utf8)
    try? Reports.klm().write(to: out.appendingPathComponent("klm.md"), atomically: true, encoding: .utf8)
    for row in fitts.rows where row.tooSmall { print("Fitts: \(row.screen) \(row.target) is \(Int(row.width)) pt wide, below \(Int(Theme.minTarget))") }
    for p in problems { print("CHECK FAILED \(p)") }
    if args.contains("--check"), !problems.isEmpty || !renders.failures.isEmpty { exit(1) }
    print("\(renders.written.count + extra.count) renders in \(out.path); visible windows: \(app.windows.filter(\.isVisible).count)")
}
