import Foundation
import FriendStorePackages
import FriendStoreRegistry

/// The next action is reconstructed from the same records that discovery, verification
/// and handoff commit. A restart never implies fresh download consent or a receipt.
public enum UpdateStep: Equatable, Sendable {
    case configure, check, download(AppRelease), share(PackageReceipt), waiting, confirmed, missingDigest

    public static func next(for entry: RegistryEntry, at now: Date) -> Self {
        let operation = entry.delivery
        let pending: Self? = switch operation?.phase {
        case .handedOff, .awaitingInstallation: .waiting
        case .installationConfirmed where operation?.version == entry.metadata.version: .confirmed
        default: nil
        }
        guard let binding = entry.updates else { return pending ?? .configure }
        guard let release = binding.release else { return pending ?? .check }
        // A later release can supersede an earlier pending transfer. Keep its history.
        if let pending, let operation, release.sha256 == operation.sha256,
           let target = AppVersion(operation.version), target == AppVersion(release.version),
           pending == .waiting || !entry.needsProfileUpdate(at: now) {
            return pending
        }
        guard canPrepare(release, for: entry, at: now) else { return pending ?? .check }
        guard let digest = release.sha256, PackageDigest.valid(digest) else { return .missingDigest }
        if let package = binding.package, package.sha256 == digest, package.size == release.size,
           package.metadata.bundleID == entry.metadata.bundleID,
           let version = AppVersion(package.metadata.version), version == AppVersion(release.version) {
            return .share(package)
        }
        return .download(release)
    }

    public static func canPrepare(_ release: AppRelease, for entry: RegistryEntry, at now: Date) -> Bool {
        if let current = AppVersion(entry.metadata.version), let remote = AppVersion(release.version) {
            return remote > current || (remote == current && entry.needsProfileUpdate(at: now))
        }
        // Imported records may have no recorded version. Their consent screen
        // shows the publisher's version, as in earlier releases.
        return AppVersion(release.version) != nil
    }
}
