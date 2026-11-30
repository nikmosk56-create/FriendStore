import AppIntents
import Foundation
import FriendStoreModels

public struct TestHTTPSIntent: AppIntent {
    public static let title: LocalizedStringResource = "Проверить HTTPS в FriendStore"
    public static var supportedModes: IntentModes { .background }
    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await runIntent(.https))
    }
}

public struct TestStorageIntent: AppIntent {
    public static let title: LocalizedStringResource = "Проверить хранилище в FriendStore"
    public static var supportedModes: IntentModes { .background }
    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await runIntent(.storage))
    }
}

public struct RunBackgroundSuiteIntent: AppIntent {
    public static let title: LocalizedStringResource = "Выполнить комплексный тест FriendStore"
    public static var supportedModes: IntentModes { .background }
    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await runIntent(.combined))
    }
}
