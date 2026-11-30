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

    static func deliver(_ record: RunRecord) async throws {
        switch await authorization() {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }
        let content = UNMutableNotificationContent()
        content.title = record.kind.title
        content.body = "\(record.outcome.title). \(record.detail)"
        let request = UNNotificationRequest(identifier: record.id.uuidString, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
    }
}

public struct OperationReport: Sendable {
    public let record: RunRecord
    public let notificationWarning: String?

    public var summary: String {
        [record.detail, notificationWarning].compactMap { $0 }.joined(separator: " ")
    }
}

public enum AppOperations {
    public static func run(_ kind: OperationKind, source: LaunchSource) async throws -> OperationReport {
        let record = try await OperationRunner.shared.run(kind, source: source)
        do {
            try await ResultNotifications.deliver(record)
            return OperationReport(record: record, notificationWarning: nil)
        } catch {
            return OperationReport(record: record, notificationWarning: "Не удалось доставить уведомление. \(error.localizedDescription)")
        }
    }
}
#endif
