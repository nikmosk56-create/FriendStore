import SwiftUI
import UserNotifications
import FriendStoreViews

@main
struct FriendStoreApp: App {
    private let notifications = ForegroundNotifications()

    init() {
        UNUserNotificationCenter.current().delegate = notifications
    }

    var body: some Scene {
        WindowGroup { FriendStoreRootView() }
    }
}

private final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
