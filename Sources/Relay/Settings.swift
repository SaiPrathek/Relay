import Foundation
import RelayCore
import Security

/// Stores the Anthropic API key in the login keychain, never in files or defaults.
enum Keychain {
    private static let service = "Relay"
    private static let account = "anthropic-api-key"

    static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ value: String) -> Bool {
        delete()
        guard !value.isEmpty else { return true }
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
        ]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class Settings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var backend: ReadingBackend {
        didSet { defaults.set(backend.rawValue, forKey: "backend") }
    }
    /// Claude model used when the backend is Claude.
    @Published var model: String {
        didSet { defaults.set(model, forKey: "model") }
    }
    /// Ollama model used when the backend is local.
    @Published var localModel: String {
        didSet { defaults.set(localModel, forKey: "localModel") }
    }

    var activeModel: String { backend == .local ? localModel : model }
    @Published private(set) var hasAPIKey = false

    // MARK: Reading the window

    /// Most frames per second taken from the window. Unchanged frames cost nothing.
    @Published var sampleRate: Double { didSet { defaults.set(sampleRate, forKey: "sampleRate") } }
    /// Stillness required before a changed window is read, so half-drawn pages are skipped.
    @Published var settle: Double { didSet { defaults.set(settle, forKey: "settle") } }
    /// Agreeing text reads needed before a change counts.
    @Published var requiredReads: Int { didSet { defaults.set(requiredReads, forKey: "requiredReads") } }
    /// Least time between model readings caused by changes outside the known fields.
    @Published var modelInterval: Double { didSet { defaults.set(modelInterval, forKey: "modelInterval") } }
    /// A full model reading at least this often.
    @Published var heartbeat: Double { didSet { defaults.set(heartbeat, forKey: "heartbeat") } }

    // MARK: Showing changes

    /// How far back the large view looks for changes.
    @Published var lookback: Lookback { didSet { defaults.set(lookback.seconds, forKey: "lookback") } }
    @Published var minImportance: Importance { didSet { defaults.set(minImportance.rawValue, forKey: "minImportance") } }

    /// Leave a thin strip of the watched window uncovered while away, so browsers
    /// keep drawing it (see docs/research/LOG.md I-18).
    @Published var keepWindowLive: Bool { didSet { defaults.set(keepWindowLive, forKey: "keepWindowLive") } }

    /// How far the user usually is from the screen when away; sizes the away view's text.
    @Published var viewingDistance: GlanceSizing.Distance {
        didSet { defaults.set(viewingDistance.rawValue, forKey: "viewingDistance") }
    }
    /// Extra text scaling for every Relay screen (macOS apps do not get Dynamic Type).
    @Published var textScale: Double { didSet { defaults.set(textScale, forKey: "textScale") } }

    /// While away, notify for changes at or above this importance (nil: never).
    @Published var notifyLevel: Importance? {
        didSet { defaults.set(notifyLevel?.rawValue ?? "off", forKey: "notifyLevel") }
    }

    /// The first-run guide was dismissed.
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: "onboarded") } }

    /// The user has seen how the camera is used, before the system prompt.
    @Published var cameraExplained: Bool { didSet { defaults.set(cameraExplained, forKey: "cameraExplained") } }

    /// What the Settings screen edits.
    var values: SettingsValues {
        get {
            var v = SettingsValues()
            v.backend = backend; v.localModel = localModel; v.model = model
            v.sampleRate = sampleRate; v.settle = settle; v.requiredReads = requiredReads
            v.modelInterval = modelInterval; v.heartbeat = heartbeat
            v.viewingDistance = viewingDistance; v.textScale = textScale
            v.lookback = lookback; v.minImportance = minImportance; v.keepWindowLive = keepWindowLive
            v.notifyLevel = notifyLevel
            return v
        }
        set {
            // Assigned only when changed, so each change is saved and published once.
            if backend != newValue.backend { backend = newValue.backend }
            if localModel != newValue.localModel { localModel = newValue.localModel }
            if model != newValue.model { model = newValue.model }
            if sampleRate != newValue.sampleRate { sampleRate = newValue.sampleRate }
            if settle != newValue.settle { settle = newValue.settle }
            if requiredReads != newValue.requiredReads { requiredReads = newValue.requiredReads }
            if modelInterval != newValue.modelInterval { modelInterval = newValue.modelInterval }
            if heartbeat != newValue.heartbeat { heartbeat = newValue.heartbeat }
            if viewingDistance != newValue.viewingDistance { viewingDistance = newValue.viewingDistance }
            if textScale != newValue.textScale { textScale = newValue.textScale }
            if lookback != newValue.lookback { lookback = newValue.lookback }
            if minImportance != newValue.minImportance { minImportance = newValue.minImportance }
            if keepWindowLive != newValue.keepWindowLive { keepWindowLive = newValue.keepWindowLive }
            if notifyLevel != newValue.notifyLevel { notifyLevel = newValue.notifyLevel }
        }
    }

    static let sampleRates = SettingsValues.sampleRates

    var triggerConfig: FrameTrigger.Config {
        var c = FrameTrigger.Config()
        // At least one and a half frame intervals: at 2 frames a second a 0.4 s settle
        // would end before the next frame could show whether the page is still drawing.
        c.settle = max(settle, 1.5 / max(sampleRate, 0.1))
        c.modelInterval = modelInterval
        c.heartbeat = heartbeat
        return c
    }

    init() {
        backend = defaults.string(forKey: "backend").flatMap(ReadingBackend.init(rawValue:)) ?? .local
        model = defaults.string(forKey: "model") ?? ScreenReading.defaultModel
        localModel = defaults.string(forKey: "localModel") ?? LocalReading.defaultModel
        let d = defaults
        func number(_ key: String, _ fallback: Double) -> Double {
            d.object(forKey: key) == nil ? fallback : d.double(forKey: key)
        }
        sampleRate = number("sampleRate", 2)
        settle = number("settle", 0.4)
        requiredReads = Int(number("requiredReads", 2))
        modelInterval = number("modelInterval", 30)
        heartbeat = number("heartbeat", 120)
        lookback = Lookback(seconds: number("lookback", 30))
        keepWindowLive = d.object(forKey: "keepWindowLive") == nil ? true : d.bool(forKey: "keepWindowLive")
        minImportance = defaults.string(forKey: "minImportance").flatMap(Importance.init(rawValue:)) ?? .normal
        viewingDistance = d.string(forKey: "viewingDistance").flatMap(GlanceSizing.Distance.init(rawValue:)) ?? .desk
        textScale = number("textScale", 1)
        cameraExplained = d.bool(forKey: "cameraExplained")
        onboarded = d.bool(forKey: "onboarded")
        let notify = d.string(forKey: "notifyLevel")
        notifyLevel = notify == "off" ? nil : notify.flatMap(Importance.init(rawValue:)) ?? .action
        hasAPIKey = apiKey() != nil
    }

    /// The reading settings, saved with each session.
    var summary: [String: String] {
        [
            "backend": backend.rawValue, "model": activeModel,
            "sampleRate": "\(sampleRate)", "settle": "\(settle)", "requiredReads": "\(requiredReads)",
            "modelInterval": "\(modelInterval)", "heartbeat": "\(heartbeat)", "lookback": "\(lookback.seconds)",
        ]
    }

    func apiKey() -> String? {
        if let key = Keychain.read(), !key.isEmpty { return key }
        if let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !key.isEmpty { return key }
        return nil
    }

    /// Returns false when the Keychain did not store it, so "Saved" is never shown falsely.
    @discardableResult
    func setAPIKey(_ key: String) -> Bool {
        let saved = Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
        hasAPIKey = apiKey() != nil
        return saved
    }
}
