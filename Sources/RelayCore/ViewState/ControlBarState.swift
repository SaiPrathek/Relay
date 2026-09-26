import Foundation

/// Everything the floating control bar shows, as plain values.
public struct ControlBarState: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case idle, recording, away, problem }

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
    public var recording: Bool
    public var away: Bool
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
        public var away: Bool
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
                    away: Bool = false, mode: SwitchMode = .manual, held: Bool = false, uncertain: Bool = false,
                    cameraFacing: Bool? = nil, hasSnapshot: Bool = false, changes: Int = 0, fastFields: Int = 0,
                    reading: Bool = false, lookback: Lookback = Lookback(seconds: 30), focus: String = "",
                    editingFocus: Bool = false, problem: Problem? = nil) {
            self.windowTitle = windowTitle
            self.appName = appName
            self.bundleID = bundleID
            self.trackingStartedAt = trackingStartedAt
            self.away = away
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
        let recording = i.trackingStartedAt != nil && i.windowTitle != nil
        var title = "Not recording"
        if recording, let start = i.trackingStartedAt {
            let s = max(0, Int(now.timeIntervalSince(start)))
            let clock = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                                  : String(format: "%02d:%02d", s / 60, s % 60)
            title = (i.away ? "Away · " : "Recording · ") + clock
        }
        var detail = "Choose a window to start"
        if recording {
            if i.mode == .camera, i.held {
                detail = "Camera on hold"
            } else if i.mode == .camera, i.cameraFacing == false {
                detail = "Camera: you're away"
            } else if i.mode == .camera, i.cameraFacing == nil {
                detail = i.uncertain ? "Camera unsure" : "Camera starting"
            } else if !i.hasSnapshot {
                detail = "First reading…"
            } else {
                detail = "\(i.changes) change\(i.changes == 1 ? "" : "s")"
            }
        }
        let status: Status = i.problem != nil ? .problem : !recording ? .idle : i.away ? .away : .recording
        return ControlBarState(windowTitle: i.windowTitle, appName: i.appName, bundleID: i.bundleID, status: status,
                               statusTitle: title, statusDetail: detail, reading: i.reading, recording: recording,
                               away: i.away, mode: i.mode, held: i.held, lookback: i.lookback, focus: i.focus,
                               editingFocus: i.editingFocus, problem: i.problem)
    }
}
