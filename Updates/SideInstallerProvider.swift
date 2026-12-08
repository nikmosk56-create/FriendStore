import Foundation
import FriendStoreKit
import FriendStoreModels
import FriendStorePackages
import FriendStoreRegistry

public struct SideInstallerProvider: Sendable {
    #if os(iOS)
    public static let shared = SideInstallerProvider(store: .shared, packages: .shared, journal: .shared)
    #endif
    let store: RegistryStore
    let packages: PackageManager
    let journal: OperationRunner

    public static func shortcutURL(_ action: ProviderAction, token: UUID) -> URL {
        var link = URLComponents()
        link.scheme = "shortcuts"
        link.host = "run-shortcut"
        link.queryItems = [URLQueryItem(name: "name", value: action.shortcut),
                           URLQueryItem(name: "input", value: "text"),
                           URLQueryItem(name: "text", value: token.uuidString)]
        return link.url!
    }

    public func start(_ action: ProviderAction, id: UUID?, selected: PackageReceipt? = nil, source: LaunchSource) async throws -> UUID {
        try await journal.check(.provider, source: source, entryID: id) {
            let token = try await store.startProvider(action, entryID: id, selected: selected)
            return (token, StageResult(.success, "Подготовлен запрос для \(action.shortcut). Ожидается выполнение в «Командах»."))
        }
    }

    public func openFailed(_ token: UUID) async throws {
        try await journal.check(.provider, source: .application) {
            try await store.failedToOpen(token)
            return ((), StageResult(.failure, "iOS не открыла «Команды». Проверьте настройку сценария."))
        }
    }

    public func file(_ token: UUID) async throws -> Data {
        let row = try await store.pending(token, action: .install)
        return try await journal.check(.packageDelivery, source: .appIntent, entryID: row.id) {
            guard let package = row.providerRequest?.package else { throw RegistryError.changed }
            let bytes = try await packages.verifiedBytes(package)
            try await store.supplied(token)
            return (bytes, StageResult(.success, "Выдан IPA \(package.metadata.version), SHA-256 \(package.sha256)."))
        }
    }

    public func report(_ token: UUID, bundleID: String, version: String?, expiry: Date) async throws -> String {
        let entryID = try await store.snapshot().entries.first {
            $0.providerRequest?.token == token && $0.installedID == bundleID
        }?.id
        return try await journal.check(.provider, source: .appIntent, entryID: entryID) {
            let detail = try await store.recordProviderProfile(token, actualID: bundleID, version: version, expiration: expiry)
            return (detail, StageResult(.success, detail))
        }
    }
}
