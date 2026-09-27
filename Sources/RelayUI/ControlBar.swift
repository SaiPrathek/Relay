import AppKit
import RelayCore
import SwiftUI

/// What the control bar asks its host to do.
public struct ControlBarActions {
    public var chooseWindow: () -> Void
    public var toggleAway: () -> Void
    public var setMode: (SwitchMode) -> Void
    public var resume: () -> Void
    public var setLookback: (Lookback) -> Void
    public var stop: () -> Void
    public var undoStop: () -> Void
    /// Starts tracking from standby, keeping the last thirty seconds.
    public var start: () -> Void
    public var editFocus: () -> Void
    public var menu: (String) -> Void
    public var fix: () -> Void
    public var dismissProblem: () -> Void

    public init(chooseWindow: @escaping () -> Void = {}, toggleAway: @escaping () -> Void = {},
                setMode: @escaping (SwitchMode) -> Void = { _ in }, resume: @escaping () -> Void = {},
                setLookback: @escaping (Lookback) -> Void = { _ in }, stop: @escaping () -> Void = {},
                undoStop: @escaping () -> Void = {},
                start: @escaping () -> Void = {},
                editFocus: @escaping () -> Void = {}, menu: @escaping (String) -> Void = { _ in },
                fix: @escaping () -> Void = {}, dismissProblem: @escaping () -> Void = {}) {
        self.chooseWindow = chooseWindow
        self.toggleAway = toggleAway
        self.setMode = setMode
        self.resume = resume
        self.setLookback = setLookback
        self.stop = stop
        self.undoStop = undoStop
        self.start = start
        self.editFocus = editFocus
        self.menu = menu
        self.fix = fix
        self.dismissProblem = dismissProblem
    }
}

/// The floating toolbar. Its most frequent action, Step away / I'm back, is the
/// widest target (Fitts' law); the grip is supplied by the host.
public struct ControlBar<Grip: View, Focus: View>: View {
    let state: ControlBarState
    let actions: ControlBarActions
    let grip: Grip
    let focusField: Focus

    public init(state: ControlBarState, actions: ControlBarActions, @ViewBuilder grip: () -> Grip,
                @ViewBuilder focusField: () -> Focus) {
        self.state = state
        self.actions = actions
        self.grip = grip()
        self.focusField = focusField()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                grip.frame(width: 14, height: 44).accessibilityHidden(true)
                windowButton.relayTarget("chooseWindow")
                divider
                status
                divider
                stepAway.relayTarget("stepAway")
                modeMenu.relayTarget("mode")
                if state.held {
                    barButton("Resume", symbol: "play.circle", help: "Camera switching is on hold. Resume it.", action: actions.resume)
                }
                lookbackMenu.relayTarget("lookback")
                if state.recording, !state.tracking, !state.stopping {
                    barButton("Start", symbol: "record.circle", tint: .red,
                              help: "Start tracking. The last 30 seconds Relay already saw are kept.", action: actions.start)
                        .relayTarget("start")
                }
                if state.stopping {
                    Spacer().frame(width: 6)
                    barButton("Undo", symbol: "arrow.uturn.backward.circle", tint: .accentColor,
                              help: "Keep tracking. Nothing was missed while stopping.", action: actions.undoStop)
                        .relayTarget("undoStop")
                } else if state.recording {
                    // Set apart from its neighbours: stopping ends the session.
                    Spacer().frame(width: 6)
                    barButton("Stop", symbol: "stop.circle", tint: .secondary,
                              help: state.tracking ? "Stop tracking. The session is saved and you can export it."
                                  : "Stop watching this window. Nothing has been saved.", action: actions.stop)
                        .relayTarget("stop")
                }
                divider
                optionsMenu.relayTarget("options")
            }
            if state.editingFocus {
                focusField
            } else {
                focusChip.relayTarget("focus")
            }
            if let problem = state.problem { problemRow(problem) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
        .relayScreen()
    }

    private var divider: some View {
        Rectangle().fill(Theme.separator).frame(width: 1, height: 30).padding(.horizontal, 2)
    }

    private var windowButton: some View {
        Button(action: actions.chooseWindow) {
            HStack(spacing: 8) {
                if let title = state.windowTitle {
                    AppIconView(bundleID: state.bundleID)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).scaledFont(12, weight: .semibold).lineLimit(1)
                        Text(state.appName ?? "").scaledFont(10).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: 190, alignment: .leading)
                } else {
                    Image(systemName: "macwindow.badge.plus").scaledFont(17)
                    Text("Choose Window").scaledFont(12, weight: .semibold)
                }
                Image(systemName: "chevron.down").scaledFont(9, weight: .bold).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle())
        .help("Choose the window Relay should watch")
        .accessibilityLabel(state.windowTitle.map { "Watching \($0). Choose another window" } ?? "Choose a window to watch")
    }

    private var status: some View {
        HStack(spacing: 7) {
            Image(systemName: statusSymbol).scaledFont(12).foregroundStyle(statusColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.statusTitle).font(.system(size: 11, weight: .semibold).monospacedDigit())
                Text(state.statusDetail).scaledFont(10).foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if state.reading { ProgressView().controlSize(.mini) }
            if state.cameraOn {
                Image(systemName: "camera.fill").scaledFont(10).foregroundStyle(.green)
                    .help("The camera is on. Frames are checked on this Mac and never saved.")
                    .accessibilityLabel("Camera on")
            }
        }
        .frame(minWidth: 150, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private var statusSymbol: String {
        switch state.status {
        case .idle: "circle.dashed"
        case .standby: "pause.circle"
        case .recording: "record.circle"
        case .away: "figure.walk"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch state.status {
        case .idle: .secondary
        case .standby: .secondary
        case .recording: .red
        case .away: .accentColor
        case .problem: .orange
        }
    }

    private var stepAway: some View {
        Button(action: actions.toggleAway) {
            HStack(spacing: 8) {
                Image(systemName: state.away ? "arrow.uturn.backward" : "figure.walk.departure").scaledFont(15)
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.away ? "I'm back" : "Step away").scaledFont(13, weight: .semibold)
                    Text(Shortcut.label).scaledFont(10).opacity(0.75)
                }
            }
            .padding(.horizontal, 14)
            .frame(minWidth: 118, minHeight: 44)
            .foregroundStyle(state.recording ? Color.white : Color.secondary)
            .background(RoundedRectangle(cornerRadius: 9).fill(state.recording ? Color.accentColor : Theme.groupFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!state.recording)
        .help("Switch between the window and the large view of what matters (\(Shortcut.label))")
        .accessibilityLabel(state.away ? "I'm back" : "Step away")
        .accessibilityHint("Shortcut \(Shortcut.spoken)")
    }

    private var modeMenu: some View {
        Menu {
            Picker("Switching", selection: Binding(get: { state.mode }, set: actions.setMode)) {
                Label("Manual: button or \(Shortcut.label)", systemImage: "hand.tap").tag(SwitchMode.manual)
                Label("Camera: when you step away or turn", systemImage: "camera").tag(SwitchMode.camera)
            }
            .pickerStyle(.inline)
        } label: {
            stacked(state.held ? "Paused" : state.mode.label, symbol: state.mode == .camera ? (state.held ? "camera.badge.clock" : "camera") : "hand.tap")
        }
        .menuStyle(.button).buttonStyle(BarButtonStyle()).menuIndicator(.hidden)
        .help("How Relay switches to the large view")
        .accessibilityLabel("Switching: \(state.mode.label)\(state.held ? ", camera paused" : "")")
    }

    private var lookbackMenu: some View {
        Menu {
            Picker("Show changes from", selection: Binding(get: { state.lookback }, set: actions.setLookback)) {
                ForEach(Lookback.presets, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            stacked(state.lookback.shortLabel, symbol: "clock.arrow.circlepath")
        }
        .menuStyle(.button).buttonStyle(BarButtonStyle()).menuIndicator(.hidden)
        .help("How far back the large view shows changes")
        .accessibilityLabel("Lookback: \(state.lookback.label)")
    }

    private var optionsMenu: some View {
        Menu {
            ForEach(Array(MenuSpec.options.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                ForEach(group) { item in
                    Button { actions.menu(item.id) } label: { Label(item.title, systemImage: item.symbol) }
                }
            }
        } label: {
            stacked("Options", symbol: "ellipsis.circle")
        }
        .menuStyle(.button).buttonStyle(BarButtonStyle()).menuIndicator(.hidden)
        .accessibilityLabel("Options")
    }

    /// Shows the current focus and opens the inline field; one click instead of a menu and a dialog.
    private var focusChip: some View {
        Button(action: actions.editFocus) {
            Label(state.focus.isEmpty ? "Set focus, e.g. a flight or a score" : "Focus: \(state.focus)",
                  systemImage: "scope")
                .scaledFont(11)
                .lineLimit(1).truncationMode(.tail).frame(maxWidth: 360, alignment: .leading)
                .foregroundStyle(state.focus.isEmpty ? .secondary : .primary)
                .padding(.horizontal, 10).frame(minHeight: Theme.minTarget)
                .background(Capsule().fill(Theme.groupFill))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, 18)
        .help("Tell Relay what matters on this page")
    }

    private func problemRow(_ problem: ControlBarState.Problem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(problem.message).scaledFont(11).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true).frame(width: 400, alignment: .leading)
            Spacer(minLength: 4)
            if let label = problem.fixLabel { Button(label, action: actions.fix).controlSize(.small) }
            Button(action: actions.dismissProblem) {
                Image(systemName: "xmark").scaledFont(9, weight: .bold).frame(width: 20, height: 20)
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss").accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }

    private func stacked(_ label: String, symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).scaledFont(16)
            Text(label).scaledFont(10)
        }
        .frame(minWidth: 50, minHeight: 44)
    }

    private func barButton(_ label: String, symbol: String, tint: Color? = nil, help: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).scaledFont(16).foregroundStyle(tint ?? .primary)
                Text(label).scaledFont(10)
            }
            .frame(minWidth: 50, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(BarButtonStyle())
        .help(help)
        .accessibilityLabel(label)
    }
}

public struct BarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(configuration.isPressed ? 0.12 : 0)))
            .opacity(isEnabled ? 1 : 0.35)
    }
}

/// The watched app's icon.
public struct AppIconView: View {
    let bundleID: String?
    public init(bundleID: String?) { self.bundleID = bundleID }
    public var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
        } else {
            Image(systemName: "macwindow").scaledFont(17)
        }
    }
}

/// Six-dot grip drawn in SwiftUI, for renders; the app uses a draggable AppKit grip.
public struct GripDots: View {
    public init() {}
    public var body: some View {
        Grid(horizontalSpacing: 2.5, verticalSpacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                GridRow { Circle().frame(width: 2.5, height: 2.5); Circle().frame(width: 2.5, height: 2.5) }
            }
        }
        .foregroundStyle(.tertiary)
    }
}
