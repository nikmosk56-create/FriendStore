#if os(iOS)
import Foundation
import FriendStoreModels
import UserNotifications

public enum ResultNotifications {
    public static func authorization() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    public static func requestPermission() async throws {
        _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
    }

    static func deliver(id: UUID, title: String, body: String) async throws {
        switch await authorization() {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
    }
}

#endif
