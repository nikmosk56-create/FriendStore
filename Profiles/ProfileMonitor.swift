#if os(iOS)
import Foundation
import UserNotifications

public struct ProfileCheck: Sendable {
    public let result: Result<ProfileMetadata, ProfileError>
    public let reminder: String?
}

public actor ProfileMonitor {
    public static let shared = ProfileMonitor()
    private var inFlight: Task<ProfileCheck, Never>?
    private static let identifier = "org.friendstore.core.profile-expiry"
    private static let receiptKey = "ProfileReminderExpiration"

    public func check() async -> ProfileCheck {
        if let inFlight { return await inFlight.value }
        let task = Task { await Self.inspect() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private static func inspect() async -> ProfileCheck {
        let center = UNUserNotificationCenter.current()
        let metadata: ProfileMetadata
        do {
            metadata = try ProfileMetadata.readOwnProfile()
        } catch {
            let issue = (error as? ProfileError) ?? .unreadable
            if issue != .unreadable { clearReminder(center) }
            return ProfileCheck(result: .failure(issue), reminder: nil)
        }
        let permission = await center.notificationSettings().authorizationStatus
        let allowed = [.authorized, .provisional, .ephemeral].contains(permission)
        let pending = await center.pendingNotificationRequests().contains { $0.identifier == identifier }
        let last = UserDefaults.standard.object(forKey: receiptKey) as? Date
        let now = Date()
        let plan = ProfileReminder.plan(expiration: metadata.expiration, now: now, allowed: allowed,
                                        previousExpiration: last, hasPending: pending)
        let note: String
        switch plan {
        case .clear:
            clearReminder(center)
            note = now >= metadata.expiration ? "Срок уже истёк." : "Требуется разрешение на уведомления."
        case .keep:
            note = pending ? "Напоминание запланировано." : "Напоминание уже передано iOS."
        case .schedule, .notifyNow:
            let content = UNMutableNotificationContent()
            content.title = "Истекает срок профиля FriendStore"
            content.body = "Срок профиля этого приложения истекает \(metadata.expiration.formatted(date: .numeric, time: .shortened))."
            var trigger: UNCalendarNotificationTrigger?
            if case let .schedule(date) = plan {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone.gmt
                let parts = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date)
                trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            }
            if last != metadata.expiration {
                // A previous profile may still have a pending or delivered warning.
                clearReminder(center)
            }
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                UserDefaults.standard.set(metadata.expiration, forKey: receiptKey)
                note = plan == .notifyNow ? "Напоминание передано iOS." : "Напоминание запланировано за сутки до окончания."
            } catch {
                note = "Не удалось запланировать напоминание. \(error.localizedDescription)"
            }
        }
        return ProfileCheck(result: .success(metadata), reminder: note)
    }

    private static func clearReminder(_ center: UNUserNotificationCenter) {
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        UserDefaults.standard.removeObject(forKey: receiptKey)
    }
}
#endif
