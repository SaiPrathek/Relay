import Foundation

/// Which changes interrupt the user while they work elsewhere.
public enum AlertThreshold: String, Codable, Sendable, CaseIterable {
    case off, action, important

    /// The least important change that alerts, or nil when alerts are off.
    public var minimum: Importance? {
        switch self {
        case .off: nil
        case .action: .action
        case .important: .important
        }
    }
}

/// How an alert reaches the user.
public enum AlertStyle: String, Codable, Sendable {
    /// Needs action: a banner over every app, full-screen ones included, that stays until dismissed.
    case banner
    /// Important: a smaller toast that hides itself after a few seconds.
    case toast
    /// The large view is showing: the change is already on it, so it flashes instead.
    case inView = "in-view"
}

/// Where the user's eyes probably are when a change arrives.
public struct AlertContext: Equatable, Sendable {
    /// Relay's large view is covering the watched window.
    public var monitoring: Bool
    /// The watched window is the frontmost window, so the user can see the change happen.
    public var watchingWindow: Bool

    public init(monitoring: Bool, watchingWindow: Bool) {
        self.monitoring = monitoring
        self.watchingWindow = watchingWindow
    }
}

public struct AlertDecision: Equatable, Sendable {
    public var style: AlertStyle
    public var sound: Bool
    /// Another alert went up moments ago: add this one to it instead of raising a new one.
    public var coalesced: Bool
}

/// Decides whether a change should interrupt the user, and how.
///
/// In record mode the user is busy in another app, often full screen, and the large view
/// is not showing, so an important change would otherwise wait unseen until they come
/// back. Alerts are limited so they stay worth reading: only changes at or above the
/// threshold, never while the user is looking at the watched window, never the same
/// change twice within a minute (the model sometimes re-raises one), and a burst of
/// changes becomes one alert.
public struct AlertPolicy: Sendable {
    public var threshold: AlertThreshold
    public var sound: Bool
    /// Changes closer together than this join the alert already showing.
    public var burstGap: TimeInterval
    /// The same change is not alerted again within this time.
    public var repeatWindow: TimeInterval

    /// Changes the user has not seen yet: not looking at the window and not in the large view.
    public private(set) var unseen = 0
    /// The most important unseen change.
    public private(set) var unseenTop: Importance?

    private var lastAlertAt: Date?
    private var recent: [String: Date] = [:]

    public init(threshold: AlertThreshold = .important, sound: Bool = true,
                burstGap: TimeInterval = 4, repeatWindow: TimeInterval = 60) {
        self.threshold = threshold
        self.sound = sound
        self.burstGap = burstGap
        self.repeatWindow = repeatWindow
    }

    /// Considers one new change; nil means it does not alert.
    public mutating func consider(_ update: RelayUpdate, context: AlertContext, now: Date) -> AlertDecision? {
        if context.watchingWindow, !context.monitoring { return nil }
        if !context.monitoring {
            unseen += 1
            if unseenTop.map({ update.importance.rank > $0.rank }) ?? true { unseenTop = update.importance }
        }
        guard let minimum = threshold.minimum, update.importance.rank >= minimum.rank else { return nil }
        recent = recent.filter { now.timeIntervalSince($0.value) < repeatWindow }
        let key = Self.key(update)
        if recent[key] != nil { return nil }
        recent[key] = now
        let coalesced = lastAlertAt.map { now.timeIntervalSince($0) < burstGap } ?? false
        lastAlertAt = now
        if context.monitoring {
            // The large view is up, often because the user stepped away from the desk:
            // a sound is what reaches them.
            return AlertDecision(style: .inView, sound: sound && !coalesced, coalesced: coalesced)
        }
        let style: AlertStyle = update.importance == .action ? .banner : .toast
        return AlertDecision(style: style, sound: sound && style == .banner && !coalesced, coalesced: coalesced)
    }

    /// The user looked: at the watched window, the large view or the recap.
    public mutating func markSeen() {
        unseen = 0
        unseenTop = nil
    }

    public mutating func reset() {
        markSeen()
        lastAlertAt = nil
        recent = [:]
    }

    /// The same change read twice (by text and then by the model, or a misread repeat)
    /// has the same field and title.
    static func key(_ update: RelayUpdate) -> String {
        "\(ChangeDetector.key(update.field ?? ""))|\(update.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))"
    }
}
