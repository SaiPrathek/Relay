import Foundation

/// Everything the floating control bar shows, as plain values.
public struct ControlBarState: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case idle, standby, recording, away, problem }

    public struct Problem: Equatable, Sendable {
        public var message: String
        public var fixLabel: String?
        public init(message: String, fixLabel: String?) {
            self.message = message
            self.fixLabel = fixLabel
        }
    }

    public var windowTitle: String?
    public var appName: String?
    public var bundleID: String?
    public var status: Status
    public var statusTitle: String
    public var statusDetail: String
    public var reading: Bool
    /// A window is chosen (standby or tracking).
    public var recording: Bool
    /// Tracking has started; in standby only the last thirty seconds are kept.
    public var tracking: Bool
    public var away: Bool
    /// Stop was pressed and can still be undone.
    public var stopping: Bool
    /// The camera is running (shown on the bar, for privacy).
    public var cameraOn: Bool
    public var mode: SwitchMode
    public var held: Bool
    public var lookback: Lookback
    public var focus: String
    public var editingFocus: Bool
    public var problem: Problem?

    public struct Input: Sendable {
        public var windowTitle: String?
        public var appName: String?
        public var bundleID: String?
        public var trackingStartedAt: Date?
        /// When the window was chosen (standby starts then).
        public var watchingSince: Date?
        public var away: Bool
        public var awayAt: Date?
        /// Seconds until the camera switches to the away view, while it is deciding.
        public var leaveIn: TimeInterval?
        /// Seconds until a pending Stop takes effect.
        public var stopIn: TimeInterval?
        public var cameraOn: Bool
        public var mode: SwitchMode
        public var held: Bool
        public var uncertain: Bool
        public var cameraFacing: Bool?
        public var hasSnapshot: Bool
        public var changes: Int
        public var fastFields: Int
        public var reading: Bool
        public var lookback: Lookback
        public var focus: String
        public var editingFocus: Bool
        public var problem: Problem?

        public init(windowTitle: String? = nil, appName: String? = nil, bundleID: String? = nil, trackingStartedAt: Date? = nil,
                    watchingSince: Date? = nil, away: Bool = false, awayAt: Date? = nil, leaveIn: TimeInterval? = nil,
                    stopIn: TimeInterval? = nil, cameraOn: Bool = false, mode: SwitchMode = .manual, held: Bool = false, uncertain: Bool = false,
                    cameraFacing: Bool? = nil, hasSnapshot: Bool = false, changes: Int = 0, fastFields: Int = 0,
                    reading: Bool = false, lookback: Lookback = Lookback(seconds: 30), focus: String = "",
                    editingFocus: Bool = false, problem: Problem? = nil) {
            self.windowTitle = windowTitle
            self.appName = appName
            self.bundleID = bundleID
            self.trackingStartedAt = trackingStartedAt
            self.watchingSince = watchingSince
            self.away = away
            self.awayAt = awayAt
            self.leaveIn = leaveIn
            self.stopIn = stopIn
            self.cameraOn = cameraOn
            self.mode = mode
            self.held = held
            self.uncertain = uncertain
            self.cameraFacing = cameraFacing
            self.hasSnapshot = hasSnapshot
            self.changes = changes
            self.fastFields = fastFields
            self.reading = reading
            self.lookback = lookback
            self.focus = focus
            self.editingFocus = editingFocus
            self.problem = problem
        }
    }

    public static func build(_ i: Input, now: Date) -> ControlBarState {
        let watching = i.windowTitle != nil && (i.watchingSince != nil || i.trackingStartedAt != nil)
        let tracking = watching && i.trackingStartedAt != nil
        func clock(_ seconds: TimeInterval) -> String {
            let s = max(0, Int(seconds))
            return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
        }
        var title = "Not recording"
        if tracking, let start = i.trackingStartedAt {
            // While away, the clock shows time away; otherwise how long tracking has run.
            title = i.away ? "Away · " + clock(now.timeIntervalSince(i.awayAt ?? start)) : "Tracking · " + clock(now.timeIntervalSince(start))
        } else if watching {
            title = "Standby"
        }
        var detail = "Choose a window to start"
        if watching {
            if let stop = i.stopIn {
                detail = tracking ? "Saving in \(max(1, Int(stop.rounded(.up)))) s…" : "Stopping in \(max(1, Int(stop.rounded(.up)))) s…"
            } else if let leave = i.leaveIn {
                detail = "Switching in \(Int(leave.rounded(.up))) s…"
            } else if i.mode == .camera, i.held {
                detail = "Camera paused"
            } else if i.mode == .camera, i.cameraFacing == nil {
                detail = i.uncertain ? "Camera unsure" : "Camera starting"
            } else if !i.hasSnapshot {
                detail = "First reading…"
            } else if !tracking {
                detail = "Last 30 s kept · \(i.changes) change\(i.changes == 1 ? "" : "s")"
            } else {
                detail = "\(i.changes) change\(i.changes == 1 ? "" : "s")"
            }
        }
        let status: Status = i.problem != nil ? .problem : !watching ? .idle : !tracking ? .standby : i.away ? .away : .recording
        return ControlBarState(windowTitle: i.windowTitle, appName: i.appName, bundleID: i.bundleID, status: status,
                               statusTitle: title, statusDetail: detail, reading: i.reading, recording: watching,
                               tracking: tracking, away: i.away, stopping: watching && i.stopIn != nil, cameraOn: i.cameraOn, mode: i.mode, held: i.held,
                               lookback: i.lookback, focus: i.focus, editingFocus: i.editingFocus, problem: i.problem)
    }
}
