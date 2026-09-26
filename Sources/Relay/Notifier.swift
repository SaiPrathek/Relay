import AppKit
import RelayCore
import UserNotifications

/// Tells the user about an urgent change while they are away: a macOS notification
/// (it reaches them even if the away view is on another Space or they are using another
/// app), and a VoiceOver announcement.
@MainActor
final class Notifier {
    private var authorized: Bool?

    func post(_ update: RelayUpdate, window: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(update.importance.label): \(update.title)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let center = UNUserNotificationCenter.current()
        Task {
            if authorized == nil {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            }
            guard authorized == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "\(update.importance.label) · \(window)"
            content.body = update.title + (update.detail.isEmpty || update.detail == "Appeared on screen" ? "" : "\n\(update.detail)")
            content.sound = .default
            content.threadIdentifier = "relay-changes"
            try? await center.add(UNNotificationRequest(identifier: update.id.uuidString, content: content, trigger: nil))
        }
    }
}
