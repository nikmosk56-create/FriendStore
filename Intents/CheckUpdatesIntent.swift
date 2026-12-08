import AppIntents
import Foundation
import FriendStoreUpdates

public struct CheckUpdatesIntent: AppIntent {
    public static let title: LocalizedStringResource = "Проверить обновления FriendStore"
    public static var supportedModes: IntentModes { .background }
    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await UpdateManager.shared.checkAll(source: .appIntent))
    }
}

public struct FriendStoreIntentsPackage: AppIntentsPackage {}
