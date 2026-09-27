import Foundation

public enum SwitchMode: String, Codable, Sendable, CaseIterable {
    case manual, camera

    public var label: String {
        switch self {
        case .manual: "Manual"
        case .camera: "Camera"
        }
    }
}

/// What made the view switch, so the user can be told (visibility of system status).
public enum SwitchCause: String, Codable, Sendable {
    case button, hotkey, camera

    /// Completes "Switched because …".
    public var reason: String {
        switch self {
        case .button: "you pressed Step away"
        case .hotkey: "you pressed \(Shortcut.label)"
        case .camera: "the camera didn't see you at the screen"
        }
    }
}

public enum AttentionChange: Equatable, Sendable {
    /// The large-text monitoring view should open.
    case leftScreen(at: Date)
    /// The detailed view is back; show the recap for the interval away.
    case returned(awayAt: Date, at: Date)
}

/// Decides when to switch between the detailed view and the monitoring view.
///
/// Camera signals are debounced so a brief glance or a missed face does not flip
/// the view. A manual toggle holds until the user explicitly resumes automation.
public struct Attention: Equatable, Sendable {
    public static let leaveDelay: TimeInterval = 3
    public static let returnDelay: TimeInterval = 1.5

    public private(set) var mode: SwitchMode
    public private(set) var monitoring = false
    /// True after a manual toggle in camera mode; camera signals are ignored until resumed.
    public private(set) var override = false
    /// True when the camera cannot tell whether the user is present.
    public private(set) var uncertain = false
    public private(set) var awayAt: Date?
    private var candidate: Bool?
    private var candidateAt: Date?

    public init(mode: SwitchMode = .manual) {
        self.mode = mode
    }

    public mutating func setMode(_ mode: SwitchMode) {
        self.mode = mode
        override = false
        uncertain = false
        clearCandidate()
    }

    /// Feeds one presence reading: true when the user is at the screen, false when
    /// away, nil when the camera cannot tell.
    @discardableResult
    public mutating func signal(present: Bool?, now: Date) -> AttentionChange? {
        guard mode == .camera, !override else { return nil }
        guard let present else {
            uncertain = true
            clearCandidate()
            return nil
        }
        uncertain = false
        let wantsMonitoring = !present
        if wantsMonitoring == monitoring {
            clearCandidate()
            return nil
        }
        if candidate != wantsMonitoring {
            candidate = wantsMonitoring
            candidateAt = now
            return nil
        }
        let delay = wantsMonitoring ? Self.leaveDelay : Self.returnDelay
        guard now.timeIntervalSince(candidateAt ?? now) >= delay else { return nil }
        return switchTo(monitoring: wantsMonitoring, now: now)
    }

    /// Manual button or shortcut. In camera mode this becomes a hold.
    @discardableResult
    public mutating func toggle(now: Date) -> AttentionChange {
        if mode == .camera { override = true }
        return switchTo(monitoring: !monitoring, now: now)!
    }

    /// Seconds until the camera will switch to the away view, while it is waiting to be
    /// sure the user has left; nil otherwise.
    public func pendingLeave(now: Date) -> TimeInterval? {
        guard mode == .camera, !override, !monitoring, candidate == true, let since = candidateAt else { return nil }
        return max(0, Self.leaveDelay - now.timeIntervalSince(since))
    }

    /// Ends a manual hold so the camera decides again.
    public mutating func resumeAutomatic() {
        override = false
        clearCandidate()
    }

    public mutating func reset() {
        self = Attention(mode: mode)
    }

    private mutating func switchTo(monitoring newValue: Bool, now: Date) -> AttentionChange? {
        guard newValue != monitoring else { return nil }
        clearCandidate()
        monitoring = newValue
        if newValue {
            awayAt = now
            return .leftScreen(at: now)
        }
        return .returned(awayAt: awayAt ?? now, at: now)
    }

    private mutating func clearCandidate() {
        candidate = nil
        candidateAt = nil
    }
}
