import AppKit
import RelayCore
import RelayUI
import SwiftUI

/// What the bar asks the AppDelegate to do.
struct BarActions {
    var chooseWindow: () -> Void
    /// Explains camera switching before the system permission prompt; calls back if the user agrees.
    var explainCamera: (@escaping () -> Void) -> Void
    var focusStarted: () -> Void
    /// Gives the keyboard back to the app the user was using.
    var focusEnded: () -> Void
    var openDashboards: () -> Void
    var openStudy: () -> Void
    var openHistory: () -> Void
    var openSettings: () -> Void
    var fix: (Problem.Fix) -> Void
    var hideBar: () -> Void
    var quit: () -> Void
}

/// Connects the control bar and the Focus field to the live model.
struct BarHost: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: Settings
    @ObservedObject var focus: FocusForm
    let actions: BarActions

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ControlBar(state: state(now: context.date), actions: barActions) {
                DragHandle()
            } focusField: {
                // Suggestions are only worked out while the field is open.
                FocusField(text: Binding(get: { focus.text }, set: { focus.typed($0) }),
                           suggestions: focus.editing ? focus.suggestions(from: model.screenLines) : [],
                           onAccept: { focus.accept($0) }, onSave: save,
                           onCancel: {
                               focus.editing = false
                               actions.focusEnded()
                           })
            }
            .environment(\.textScale, settings.textScale)
        }
        .background(VisualEffect(material: .popover, draggable: true))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
    }

    private func state(now: Date) -> ControlBarState {
        let t = model.target
        return ControlBarState.build(.init(
            windowTitle: t?.displayName, appName: t?.appName, bundleID: t?.bundleID,
            trackingStartedAt: model.isTracking ? model.timeline.trackingStartedAt : nil,
            watchingSince: model.watchingSince, away: model.monitoring, awayAt: model.attention.awayAt,
            leaveIn: model.attention.pendingLeave(now: now),
            stopIn: model.stoppingAt.map { max(0, $0.timeIntervalSince(now)) },
            cameraOn: model.isRecording && model.attention.mode == .camera && model.cameraFacing != nil,
            mode: model.attention.mode, held: model.attention.override,
            uncertain: model.attention.uncertain, cameraFacing: model.cameraFacing,
            hasSnapshot: model.timeline.snapshot != nil, changes: model.timeline.updates.count,
            fastFields: model.fieldsLocated, reading: model.reading, lookback: settings.lookback, focus: model.focus,
            editingFocus: focus.editing,
            problem: model.problem.map { .init(message: $0.message, fixLabel: $0.fix.map(Self.fixLabel)) }), now: now)
    }

    private var barActions: ControlBarActions {
        ControlBarActions(
            chooseWindow: actions.chooseWindow,
            toggleAway: { model.toggleMonitoring() },
            setMode: { mode in
                if mode == .camera, !settings.cameraExplained {
                    actions.explainCamera {
                        settings.cameraExplained = true
                        model.setMode(.camera)
                    }
                } else {
                    model.setMode(mode)
                }
            },
            resume: { model.resumeAutomatic() },
            setLookback: { settings.lookback = $0 },
            stop: { model.stop() },
            undoStop: { model.undoStop() },
            start: { model.startTracking() },
            editFocus: {
                focus.begin(model.focus)
                actions.focusStarted()
            },
            menu: { id in
                switch id {
                case "history": actions.openHistory()
                case "dashboards": actions.openDashboards()
                case "study": actions.openStudy()
                case "settings": actions.openSettings()
                case "hide": actions.hideBar()
                case "quit": actions.quit()
                default: break
                }
            },
            fix: { if let f = model.problem?.fix { actions.fix(f) } },
            dismissProblem: { model.problem = nil })
    }

    private func save() {
        let text = focus.text.trimmingCharacters(in: .whitespaces)
        model.focus = text
        model.study.log("focus", text)
        if let json = try? JSONEncoder().encode(focus.tracker.summary(final: text)),
           let detail = String(data: json, encoding: .utf8) {
            model.study.log("text-entry", detail)
        }
        focus.editing = false
        actions.focusEnded()
        model.focusChanged()
    }

    static func fixLabel(_ fix: Problem.Fix) -> String {
        switch fix {
        case .screenPermission: "Open Screen Recording Settings"
        case .cameraPermission: "Open Camera Settings"
        case .settings: "Open Settings"
        case .chooseWindow: "Choose Window"
        case .showWindow: "Show Window"
        }
    }
}

/// The Focus field's editing state and keystroke count.
@MainActor
final class FocusForm: ObservableObject {
    @Published var editing = false
    @Published private(set) var text = ""
    private(set) var tracker = KeystrokeTracker()
    private var engineLines: [String] = []
    private var engine = SuggestionEngine(lines: [])

    func begin(_ current: String) {
        text = current
        tracker = KeystrokeTracker()
        editing = true
    }

    func typed(_ new: String) {
        tracker.edit(from: text, to: new, at: Date())
        text = new
    }

    func accept(_ suggestion: String) {
        tracker.accept(at: Date())
        text = suggestion
    }

    func suggestions(from lines: [String]) -> [String] {
        if lines != engineLines {
            engineLines = lines
            engine = SuggestionEngine(lines: lines)
        }
        return engine.suggest(for: text).filter { $0.lowercased() != text.lowercased() }
    }
}

/// A background that moves its window when dragged; SwiftUI content otherwise
/// swallows the mouse-down that `isMovableByWindowBackground` relies on.
final class DraggableEffectView: NSVisualEffectView {
    var draggable = false
    override var mouseDownCanMoveWindow: Bool { draggable }
    override func mouseDown(with event: NSEvent) {
        if draggable { window?.performDrag(with: event) } else { super.mouseDown(with: event) }
    }
}

/// Six-dot grip at the leading edge of the bar.
struct DragHandle: NSViewRepresentable {
    final class GripView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.tertiaryLabelColor.setFill()
            for row in 0..<3 {
                for col in 0..<2 {
                    let x = bounds.midX - 3.5 + CGFloat(col) * 5
                    let y = bounds.midY - 6.5 + CGFloat(row) * 5
                    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 2.5, height: 2.5)).fill()
                }
            }
        }
    }
    func makeNSView(context: Context) -> GripView { GripView() }
    func updateNSView(_ view: GripView, context: Context) {}
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var draggable = false
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = DraggableEffectView()
        view.draggable = draggable
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
