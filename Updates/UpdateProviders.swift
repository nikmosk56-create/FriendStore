import Foundation
import FriendStoreRegistry
import FriendStorePackages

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
    func prepareForExternalSigning(_ package: PackageReceipt, in cache: PackageManager) async throws -> URL
    func sign(_ package: PackageReceipt, file: URL) async throws -> ProviderResult<URL>
}

public protocol InstallationProvider: Sendable {
    func observedInstallation(for entry: RegistryEntry) -> InstallationReceipt?
    func install(_ package: PackageReceipt, file: URL) async throws -> ProviderResult<InstallationReceipt>
}

extension SigningProvider {
    public func prepareForExternalSigning(_ package: PackageReceipt, in cache: PackageManager) async throws -> URL {
        try await cache.makeHandoffCopy(package)
    }
}

extension InstallationProvider {
    public func observedInstallation(for entry: RegistryEntry) -> InstallationReceipt? {
        guard entry.id == RegistryStore.ownID, entry.metadata.source == .installed,
              let operation = entry.delivery, operation.phase == .installationConfirmed,
              operation.bundleID == entry.metadata.bundleID, operation.version == entry.metadata.version else { return nil }
        return InstallationReceipt(bundleID: operation.bundleID, version: operation.version, confirmedAt: operation.changedAt)
    }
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
