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

    renders.finish()
    print("\(renders.written.count) renders in \(out.path); visible windows: \(app.windows.filter(\.isVisible).count)")
}
