import Foundation
import UserNotifications
import SystemMonitor

/// Shows `DiskWatch` alerts as system notifications. Clicking one opens the Disk tab.
final class DiskAlertNotifier: NSObject, UNUserNotificationCenterDelegate {

    /// Called on the main thread when the user clicks a notification.
    var openDiskTab: (() -> Void)?

    private static let identifier = "disk-alert"
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    /// Asked ahead of time, because a first prompt would otherwise appear in the
    /// middle of the emergency the notification is warning about.
    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(_ alert: DiskAlert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.message
        content.sound = .default
        // The same identifier replaces an older alert instead of stacking up.
        center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil))
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// A menu bar app counts as frontmost surprisingly often, so show it regardless.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            self?.openDiskTab?()
            completionHandler()
        }
    }
}
