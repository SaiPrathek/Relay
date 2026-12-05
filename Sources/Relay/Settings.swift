import Foundation
import RelayCore
import Security
import UserNotifications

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

    // MARK: Alerts

    /// Which changes raise an alert while the user works in another app.
    @Published var alertThreshold: AlertThreshold { didSet { defaults.set(alertThreshold.rawValue, forKey: "alertThreshold") } }
    /// A sound with needs-action banners, and with alerts while the large view is up.
    @Published var alertSound: Bool { didSet { defaults.set(alertSound, forKey: "alertSound") } }
    /// Also post macOS notifications, which reach a locked screen and Notification Center.
    @Published var alertNotifications: Bool {
        didSet {
            defaults.set(alertNotifications, forKey: "alertNotifications")
            if alertNotifications, Bundle.main.bundleIdentifier != nil {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
        }
    }

    static let sampleRates: [Double] = [0.2, 0.5, 1, 2, 4]

    var triggerConfig: FrameTrigger.Config {
        var c = FrameTrigger.Config()
        c.settle = settle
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
        alertThreshold = d.string(forKey: "alertThreshold").flatMap(AlertThreshold.init(rawValue:)) ?? .important
        alertSound = d.object(forKey: "alertSound") == nil ? true : d.bool(forKey: "alertSound")
        alertNotifications = d.bool(forKey: "alertNotifications")
        hasAPIKey = apiKey() != nil
    }

    /// The reading settings, saved with each session.
    var summary: [String: String] {
        [
            "backend": backend.rawValue, "model": activeModel,
            "sampleRate": "\(sampleRate)", "settle": "\(settle)", "requiredReads": "\(requiredReads)",
            "modelInterval": "\(modelInterval)", "heartbeat": "\(heartbeat)", "lookback": "\(lookback.seconds)",
            "alerts": alertThreshold.rawValue,
        ]
    }

    func apiKey() -> String? {
        if let key = Keychain.read(), !key.isEmpty { return key }
        if let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !key.isEmpty { return key }
        return nil
    }

    func setAPIKey(_ key: String) {
        Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
        hasAPIKey = apiKey() != nil
    }
}
