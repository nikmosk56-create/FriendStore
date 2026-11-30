import AppIntents
import Foundation
import FriendStoreKit
import FriendStoreModels

public struct FriendStoreIntentsPackage: AppIntentsPackage {}

public struct RunCoreTestIntent: AppIntent {
    public static let title: LocalizedStringResource = "Выполнить тест FriendStore"
    public static var description: IntentDescription? {
        IntentDescription("Проверяет обработку JSON на устройстве и сохраняет результат в журнал.")
    }
    public static var supportedModes: IntentModes { .background }

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let report = try await AppOperations.run(.control, source: .appIntent)
        guard report.record.outcome == .success else { throw IntentFailure(message: report.summary) }
        return .result(value: report.summary)
    }
}

private struct IntentFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
