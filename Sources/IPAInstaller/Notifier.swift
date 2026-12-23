import Foundation
import IPAInstallerCore
@preconcurrency import UserNotifications

enum Notifier {
    static func requestAuthorizationIfNeeded() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    static func notifyQueueFinished(_ summary: QueueSummary) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = Strings.appName
        content.body = Strings.summary(summary)
        content.sound = .default
        let request = UNNotificationRequest(identifier: "queue-finished-\(UUID().uuidString)",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
