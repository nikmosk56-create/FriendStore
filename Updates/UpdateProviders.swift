import Foundation
import FriendStoreRegistry

public enum ProviderResult<Evidence: Sendable>: Sendable {
    case requiresExternalAction(String)
    case completed(Evidence)
}

public struct InstallationReceipt: Sendable {
    public let bundleID: String
    public let version: String
    public let confirmedAt: Date

    public init(bundleID: String, version: String, confirmedAt: Date) {
        self.bundleID = bundleID
        self.version = version
        self.confirmedAt = confirmedAt
    }
}

public protocol SigningProvider: Sendable {
    func sign(_ package: PackageReceipt, file: URL) async throws -> ProviderResult<URL>
}

public protocol InstallationProvider: Sendable {
    func install(_ package: PackageReceipt, file: URL) async throws -> ProviderResult<InstallationReceipt>
}

public struct ExternalProvider: SigningProvider, InstallationProvider {
    public init() {}
    public func sign(_ package: PackageReceipt, file: URL) async throws -> ProviderResult<URL> {
        .requiresExternalAction("Для подписи используйте Xcode с разрешённой командой разработчика.")
    }
    public func install(_ package: PackageReceipt, file: URL) async throws -> ProviderResult<InstallationReceipt> {
        .requiresExternalAction("Установку и подтверждение версии выполняет выбранный вами канал распространения.")
    }
}
