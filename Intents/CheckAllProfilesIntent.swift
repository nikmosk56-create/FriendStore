import AppIntents
import Foundation
import FriendStoreRegistry

public struct CheckAllProfilesIntent: AppIntent {
    public static let title: LocalizedStringResource = "Проверить все профили FriendStore"
    public static var supportedModes: IntentModes { .background }
    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await RegistryChecks.shared.all(source: .appIntent))
    }
}
