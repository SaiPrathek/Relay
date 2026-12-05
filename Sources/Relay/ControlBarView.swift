import AppKit
import RelayCore
import SwiftUI

/// What the control bar asks the AppDelegate to do.
struct BarActions {
    var chooseWindow: () -> Void
    var setFocus: () -> Void
    var openDashboards: () -> Void
    var openStudy: () -> Void
    var openHistory: () -> Void
    var openSettings: () -> Void
    var fix: (Problem.Fix) -> Void
    var quit: () -> Void
}

/// The floating toolbar, styled after the macOS screenshot and recording toolbar.
struct ControlBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: Settings
    let actions: BarActions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                DragHandle().frame(width: 14, height: 44).help("Drag to move")
                BarButton(icon: "xmark", label: nil, help: "Quit Relay", action: actions.quit)
                    .frame(width: 30)
                divider
                windowButton
                divider
                status
                divider
                BarButton(icon: model.monitoring ? "arrow.uturn.backward.circle" : "figure.walk.departure",
                          label: model.monitoring ? "I'm back" : "Step away",
                          tint: model.monitoring ? .accentColor : nil,
                          help: "Switch between the window and the large view of what matters (⌥⇧R)") {
                    model.toggleMonitoring()
                }
                .disabled(!model.isRecording)
                modeMenu
                if model.attention.override {
                    BarButton(icon: "arrow.uturn.backward.circle", label: "Resume", tint: .yellow,
                              help: "Camera switching is on hold after a manual switch. Resume it.") {
                        model.resumeAutomatic()
                    }
                }
                lookbackMenu
                if model.isRecording {
                    BarButton(icon: "stop.fill", label: "Stop", tint: .red,
                              help: "Stop recording. The session is saved and you can export it.") {
                        model.stop()
                    }
                }
                divider
                moreMenu
            }
            if let problem = model.problem {
                ProblemRow(problem: problem, fix: actions.fix) { model.problem = nil }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(VisualEffect(draggable: true))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 30).padding(.horizontal, 4)
    }

    private var windowButton: some View {
        Button(action: actions.chooseWindow) {
            HStack(spacing: 8) {
                if let target = model.target {
                    AppIcon(bundleID: target.bundleID)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.displayName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(target.appName).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: 190, alignment: .leading)
                } else {
                    Image(systemName: "macwindow.badge.plus").font(.system(size: 17))
                    Text("Choose Window").font(.system(size: 12, weight: .semibold))
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle())
        .help("Choose the window Relay should watch")
    }

    private var modeMenu: some View {
        Menu {
            Picker("Switching", selection: Binding(get: { model.attention.mode }, set: { model.setMode($0) })) {
                Label("Manual — button or ⌥⇧R", systemImage: "hand.tap").tag(SwitchMode.manual)
                Label("Camera — when you step away or turn", systemImage: "camera").tag(SwitchMode.camera)
            }
            .pickerStyle(.inline)
            if model.attention.override {
                Divider()
                Button("Resume automatic switching") { model.resumeAutomatic() }
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: model.attention.mode == .camera ? "camera" : "hand.tap").font(.system(size: 16))
                Text(model.attention.override ? "Held" : model.attention.mode.label).font(.system(size: 10))
            }
            .frame(width: 58, height: 44)
        }
        .menuStyle(.button)
        .buttonStyle(BarButtonStyle())
        .menuIndicator(.hidden)
        .help("How Relay switches to the large view")
    }

    private var status: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 7) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(statusTitle(context.date)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    Text(statusDetail).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if model.reading { ProgressView().controlSize(.mini).help("The model is reading the window") }
                if model.alerts.unseen > 0 { unseenBadge }
            }
            .frame(minWidth: 140, alignment: .leading)
            .padding(.horizontal, 6)
        }
    }

    /// Changes that arrived while the user was in another app, coloured by the most important.
    private var unseenBadge: some View {
        let top = model.alerts.unseenTop ?? .normal
        return Button { model.markAlertsSeen("badge") } label: {
            Text("\(model.alerts.unseen) new").font(.system(size: 10, weight: .bold)).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Palette.color(top).opacity(top == .normal ? 0.35 : 0.9)))
                .foregroundStyle(top == .normal ? Color.primary : Color.black)
        }
        .buttonStyle(.plain)
        .help("Changes you have not seen since you left the window. Click to clear.")
    }

    private var statusColor: Color {
        if model.problem != nil { return .orange }
        return model.isRecording ? .red : .gray
    }

    private func statusTitle(_ now: Date) -> String {
        guard model.isRecording, let start = model.timeline.trackingStartedAt else { return "Not recording" }
        let s = Int(now.timeIntervalSince(start))
        let clock = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                              : String(format: "%02d:%02d", s / 60, s % 60)
        return (model.monitoring ? "Away · " : "Recording ") + clock
    }

    private var statusDetail: String {
        guard model.isRecording else { return "Choose a window to start" }
        if model.attention.mode == .camera {
            if model.attention.override { return "Manual hold" }
            switch model.cameraFacing {
            case false?: return "Camera: you're away"
            case nil: return model.attention.uncertain ? "Camera unsure" : "Camera starting"
            case true?: break
            }
        }
        if model.timeline.snapshot == nil { return "First reading…" }
        let n = model.timeline.updates.count
        return "\(n) change\(n == 1 ? "" : "s") · \(model.fieldsLocated) fast field\(model.fieldsLocated == 1 ? "" : "s")"
    }

    private var lookbackMenu: some View {
        Menu {
            Picker("Show changes from", selection: $settings.lookback) {
                ForEach(Lookback.presets, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 16))
                Text(settings.lookback.shortLabel).font(.system(size: 10))
            }
            .frame(width: 46, height: 44)
        }
        .menuStyle(.button)
        .buttonStyle(BarButtonStyle())
        .menuIndicator(.hidden)
        .help("How far back the large view shows changes")
    }

    private var moreMenu: some View {
        Menu {
            Button(model.focus.isEmpty ? "Set Focus…" : "Focus: \(model.focus)…", action: actions.setFocus)
            Button("History and Saved Changes…", action: actions.openHistory)
            Button("Open Demo Dashboards", action: actions.openDashboards)
            Divider()
            Button("Study Console…", action: actions.openStudy)
            Button("Settings…", action: actions.openSettings)
            Divider()
            Button("Quit Relay", action: actions.quit)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "ellipsis.circle").font(.system(size: 16))
                Text("Options").font(.system(size: 10))
            }
            .frame(width: 54, height: 44)
        }
        .menuStyle(.button)
        .buttonStyle(BarButtonStyle())
        .menuIndicator(.hidden)
    }
}

struct BarButton: View {
    let icon: String
    let label: String?
    var tint: Color?
    var help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: label == nil ? 12 : 16, weight: label == nil ? .bold : .regular))
                    .foregroundStyle(tint ?? .primary)
                if let label { Text(label).font(.system(size: 10)) }
            }
            .frame(minWidth: label == nil ? 26 : 52, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle())
        .help(help)
    }
}

struct BarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(configuration.isPressed ? 0.18 : 0)))
            .opacity(isEnabled ? 1 : 0.35)
    }
}

struct ProblemRow: View {
    let problem: Problem
    let fix: (Problem.Fix) -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(problem.message).font(.system(size: 11)).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 400, alignment: .leading)
            Spacer(minLength: 4)
            if let f = problem.fix {
                Button(fixLabel(f)) { fix(f) }.controlSize(.small)
            }
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss")
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }

    private func fixLabel(_ fix: Problem.Fix) -> String {
        switch fix {
        case .screenPermission: "Open Screen Recording Settings"
        case .cameraPermission: "Open Camera Settings"
        case .settings: "Open Settings"
        case .chooseWindow: "Choose Window"
        }
    }
}

struct AppIcon: View {
    let bundleID: String?
    var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
        } else {
            Image(systemName: "macwindow").font(.system(size: 17))
        }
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
            NSColor.white.withAlphaComponent(0.45).setFill()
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
