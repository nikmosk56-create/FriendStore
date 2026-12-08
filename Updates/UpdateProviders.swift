import Foundation
import FriendStoreRegistry
import FriendStorePackages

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

public struct ExternalProvider: Sendable {
    public init() {}
    public func observedInstallation(for entry: RegistryEntry) -> InstallationReceipt? {
        guard entry.id == RegistryStore.ownID, entry.metadata.source == .installed,
              let operation = entry.delivery, operation.phase == .installationConfirmed,
              operation.bundleID == entry.metadata.bundleID, operation.version == entry.metadata.version else { return nil }
        return InstallationReceipt(bundleID: operation.bundleID, version: operation.version, confirmedAt: operation.changedAt)
    }
}
