import Foundation

/// Everything the Settings screen edits, as plain values.
public struct SettingsValues: Equatable, Sendable {
    public var backend: ReadingBackend = .local
    public var localModel = LocalReading.defaultModel
    public var model = ScreenReading.defaultModel
    public var sampleRate = 2.0
    public var settle = 0.4
    public var requiredReads = 2
    public var modelInterval = 30.0
    public var heartbeat = 120.0
    public var viewingDistance: GlanceSizing.Distance = .desk
    public var textScale = 1.0
    public var lookback = Lookback(seconds: 30)
    public var minImportance: Importance = .normal
    public var keepWindowLive = true
    public var notifyLevel: Importance? = .action

    public init() {}

    public static let sampleRates: [Double] = [0.2, 0.5, 1, 2, 4]

    public static func rateLabel(_ fps: Double) -> String {
        fps >= 1 ? "\(Int(fps)) time\(fps == 1 ? "" : "s") a second" : "every \(Int(1 / fps)) seconds"
    }
}

/// What Settings shows but does not edit: permissions, the key and the model check.
public struct SettingsStatus: Equatable, Sendable {
    public var hasAPIKey = false
    public var keySaved = false
    public var checking = false
    /// "Ready", or what is wrong with the local model.
    public var localStatus: String?
    public var screenAllowed = false
    public var cameraAllowed = false

    public init(hasAPIKey: Bool = false, keySaved: Bool = false, checking: Bool = false, localStatus: String? = nil,
                screenAllowed: Bool = false, cameraAllowed: Bool = false) {
        self.hasAPIKey = hasAPIKey
        self.keySaved = keySaved
        self.checking = checking
        self.localStatus = localStatus
        self.screenAllowed = screenAllowed
        self.cameraAllowed = cameraAllowed
    }
}
