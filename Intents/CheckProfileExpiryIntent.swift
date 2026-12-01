import AppIntents
import Foundation
import FriendStoreProfiles
import FriendStoreRegistry

public struct CheckProfileExpiryIntent: AppIntent {
    public static let title: LocalizedStringResource = "Проверить срок профиля FriendStore"
    public static var supportedModes: IntentModes { .background }
    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let check = try await RegistryChecks.shared.own(source: .appIntent)
        let metadata = try check.result.get()
        let date = Date.FormatStyle(date: .numeric, time: .shortened, locale: Locale(identifier: "ru"))
        let text = "Создан \(metadata.creation.formatted(date)). Действует до \(metadata.expiration.formatted(date)). \(metadata.status(at: Date()))"
        return .result(value: [text, check.reminder].compactMap { $0 }.joined(separator: " "))
    }
}
