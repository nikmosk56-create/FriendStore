import AppIntents
import Foundation
import FriendStoreRegistry
import FriendStoreUpdates
import UniformTypeIdentifiers

private func requestID(_ input: String) throws -> UUID {
    guard let id = UUID(uuidString: input.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw RegistryError.invalid }
    return id
}

public struct VerifiedIPAIntent: AppIntent {
    public static let title: LocalizedStringResource = "Получить проверенный IPA FriendStore"
    public static var supportedModes: IntentModes { .background }
    @Parameter(title: "Номер запроса") public var request: String
    public init() {}
    public func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let bytes = try await SideInstallerProvider.shared.file(requestID(request))
        return .result(value: IntentFile(data: bytes, filename: "FriendStore-Package.ipa",
                                         type: UTType(filenameExtension: "ipa") ?? .data))
    }
}

public struct ProviderTargetIntent: AppIntent {
    public static let title: LocalizedStringResource = "Получить Bundle ID для продления"
    public static var supportedModes: IntentModes { .background }
    @Parameter(title: "Номер запроса") public var request: String
    public init() {}
    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let row = try await RegistryStore.shared.pending(requestID(request), action: .refresh)
        guard let id = row.installedID else { throw RegistryError.unmapped }
        return .result(value: id)
    }
}

public struct BeginProviderRefreshIntent: AppIntent {
    public static let title: LocalizedStringResource = "Подготовить запрос продления FriendStore"
    public static var supportedModes: IntentModes { .background }
    public init() {}
    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let token = try await SideInstallerProvider.shared.start(.refreshAll, id: nil, source: .appIntent)
        return .result(value: token.uuidString)
    }
}

public struct ProviderProfileIntent: AppIntent {
    public static let title: LocalizedStringResource = "Записать сведения профиля от провайдера"
    public static var supportedModes: IntentModes { .background }
    @Parameter(title: "Номер запроса") public var request: String
    @Parameter(title: "Фактический Bundle ID") public var bundleID: String
    @Parameter(title: "Версия") public var version: String?
    @Parameter(title: "Дата окончания профиля") public var expiration: Date
    public init() {}
    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let report = try await SideInstallerProvider.shared.report(requestID(request), bundleID: bundleID,
                                                                  version: version, expiry: expiration)
        do {
            _ = try await RegistryChecks.updateWarnings()
            return .result(value: report)
        } catch {
            return .result(value: report + " Предупреждения пока не перепланированы.")
        }
    }
}
