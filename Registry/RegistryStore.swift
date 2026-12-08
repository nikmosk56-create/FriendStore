import Foundation
import FriendStoreProfiles

public actor RegistryStore {
    public static let ownID = UUID(uuidString: "29FCC20F-84DF-40C5-A795-517B8F75E440")!
    public static let changed = Notification.Name("FriendStoreCore.registryChanged")
    #if os(iOS)
    public static let shared = RegistryStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("FriendStoreCore"),
        ownBundleID: Bundle.main.bundleIdentifier ?? "org.friendstore.core",
        originalID: "org.friendstore.core", version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    )
    #endif
    private let directory: URL
    private let originalID: String?
    private let ownMetadata: AppMetadata
    private let readOwn: @Sendable () throws -> ProfileMetadata

    init(directory: URL, ownBundleID: String, originalID: String? = nil, version: String,
         readOwn: @escaping @Sendable () throws -> ProfileMetadata = { try ProfileMetadata.readOwnProfile() }) {
        self.directory = directory
        self.originalID = originalID
        ownMetadata = AppMetadata(name: "FriendStore Core", bundleID: ownBundleID, version: version, source: .installed)
        self.readOwn = readOwn
    }

    private var file: URL { directory.appendingPathComponent("registry-v1.json") }

    public func snapshot() throws -> RegistrySnapshot {
        var snapshot: RegistrySnapshot
        do { snapshot = try JSONDecoder().decode(RegistrySnapshot.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            snapshot = RegistrySnapshot(entries: [], thresholds: [24])
        }
        guard snapshot.entries.count <= 256, snapshot.thresholds.isSubset(of: [48, 24, 6]),
              Set(snapshot.entries.map(\.id)).count == snapshot.entries.count,
              Set(snapshot.entries.map { $0.metadata.bundleID.lowercased() }).count == snapshot.entries.count,
              snapshot.entries.allSatisfy({ ($0.id == Self.ownID) == ($0.metadata.source == .installed) }) else {
            throw RegistryError.damaged
        }
        if !snapshot.entries.contains(where: { $0.id == Self.ownID }) {
            snapshot.entries.append(RegistryEntry(id: Self.ownID, metadata: ownMetadata))
        }
        if let index = snapshot.entries.firstIndex(where: { $0.id == Self.ownID }) { snapshot.entries[index].originalID = originalID }
        return snapshot
    }

    func save(_ state: RegistrySnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: file, options: .atomic)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    @discardableResult
    public func put(_ input: AppMetadata, editing id: UUID? = nil, now: Date = .now) throws -> UUID {
        try put(input, editing: id, now: now, package: nil)
    }

    private func put(_ input: AppMetadata, editing id: UUID?, now: Date, package: PackageReceipt?) throws -> UUID {
        var info = input
        info.name = info.name.trimmingCharacters(in: .whitespacesAndNewlines)
        info.bundleID = info.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        let labels = info.bundleID.components(separatedBy: ".")
        guard !info.name.isEmpty, info.name.count <= 200, info.version.count <= 80,
              !info.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !info.version.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              info.bundleID.utf8.count <= 255, labels.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }),
              (info.creation == nil && info.expiration == nil) ||
              (info.creation != nil && info.expiration != nil && info.creation! < info.expiration!) else {
            throw RegistryError.invalid
        }
        guard id != Self.ownID, info.source != .installed,
              info.bundleID.lowercased() != ownMetadata.bundleID.lowercased() else { throw RegistryError.own }
        var state = try snapshot()
        let match = state.entries.first { $0.metadata.bundleID.lowercased() == info.bundleID.lowercased() }
        let key: UUID
        if let id {
            guard state.entries.contains(where: { $0.id == id }) else { throw RegistryError.notFound }
            guard match == nil || match?.id == id else { throw RegistryError.duplicate }
            key = id
        } else if let match {
            guard info.source == .ipa || info.source == .profile else { throw RegistryError.duplicate }
            key = match.id
        } else {
            guard state.entries.count < 256 else { throw RegistryError.full }
            key = UUID()
        }
        var entry = RegistryEntry(id: key, metadata: info, checkedAt: now)
        if let prior = state.entries.first(where: { $0.id == key }),
           prior.metadata.bundleID == info.bundleID {
            entry.delivery = prior.delivery
            entry.localPackage = prior.localPackage
            entry.mappedID = prior.mappedID
            entry.providerObservation = prior.providerObservation
            entry.providerRequest = prior.providerRequest
            if let previous = prior.updates {
                entry.updates = prior.metadata.version == info.version ? previous : UpdateBinding(source: previous.source)
            }
        }
        if let package { entry.localPackage = package }
        if let index = state.entries.firstIndex(where: { $0.id == key }) { state.entries[index] = entry }
        else { state.entries.append(entry) }
        try save(state)
        return key
    }

    public func remember(_ package: PackageReceipt) throws -> UUID {
        let ownPackageID = originalID ?? ownMetadata.bundleID
        guard package.metadata.bundleID == ownPackageID else {
            return try put(package.metadata, editing: nil, now: .now, package: package)
        }
        let id = Self.ownID
        var state = try snapshot()
        guard let index = state.entries.firstIndex(where: { $0.id == id }),
              state.entries[index].packageID == package.metadata.bundleID else { throw RegistryError.mismatch }
        state.entries[index].localPackage = package
        try save(state)
        return id
    }

    public func bind(_ id: UUID, to source: UpdateSource?) throws {
        var state = try snapshot()
        guard let index = state.entries.firstIndex(where: { $0.id == id }) else { throw RegistryError.notFound }
        if state.entries[index].updates?.source == source { return }
        state.entries[index].updates = source.map(UpdateBinding.init)
        try save(state)
    }

    public func commit(_ binding: UpdateBinding, for id: UUID) throws {
        var state = try snapshot()
        guard let index = state.entries.firstIndex(where: { $0.id == id }),
              state.entries[index].updates?.generation == binding.generation else { throw RegistryError.changed }
        state.entries[index].updates = binding
        try save(state)
    }

    public func beginDelivery(_ id: UUID, package: PackageReceipt) throws -> DeliveryOperation {
        var state = try snapshot()
        guard let index = state.entries.firstIndex(where: { $0.id == id }),
              (state.entries[index].updates?.package == package || state.entries[index].localPackage == package),
              state.entries[index].packageID == package.metadata.bundleID else { throw RegistryError.changed }
        let operation = DeliveryOperation(id: UUID(), bundleID: state.entries[index].metadata.bundleID,
                                          version: package.metadata.version, sha256: package.sha256,
                                          previousVersion: state.entries[index].metadata.version, phase: .packageVerified,
                                          detail: "Проверяем сохранённый IPA перед передачей.", changedAt: .now)
        state.entries[index].delivery = operation
        try save(state)
        return operation
    }

    @discardableResult
    public func moveDelivery(_ id: UUID, attempt: UUID, to phase: DeliveryPhase, detail: String) throws -> DeliveryOperation {
        var state = try snapshot()
        guard let index = state.entries.firstIndex(where: { $0.id == id }),
              var operation = state.entries[index].delivery, operation.id == attempt else { throw RegistryError.changed }
        switch (operation.phase, phase) {
        case (.packageVerified, .awaitingSignature), (.packageVerified, .failed),
             (.awaitingSignature, .handedOff), (.awaitingSignature, .packageVerified),
             (.awaitingSignature, .failed), (.awaitingSignature, .awaitingInstallation),
             (.handedOff, .awaitingInstallation):
            break
        default: throw RegistryError.changed
        }
        operation.phase = phase
        operation.detail = detail
        operation.changedAt = .now
        state.entries[index].delivery = operation
        try save(state)
        return operation
    }

    public func remove(_ id: UUID) throws {
        guard id != Self.ownID else { throw RegistryError.own }
        var state = try snapshot()
        guard let index = state.entries.firstIndex(where: { $0.id == id }) else { throw RegistryError.notFound }
        state.entries.remove(at: index)
        try save(state)
    }

    public func setThresholds(_ hours: Set<Int>) throws {
        guard hours.isSubset(of: [48, 24, 6]) else { throw RegistryError.invalid }
        var state = try snapshot()
        state.thresholds = hours
        try save(state)
    }

    public func setThreshold(_ hour: Int, enabled: Bool) throws {
        var hours = try snapshot().thresholds
        if enabled { hours.insert(hour) } else { hours.remove(hour) }
        try setThresholds(hours)
    }

    func check(all: Bool, now: Date = .now) throws -> (RegistrySnapshot, Result<ProfileMetadata, ProfileError>) {
        var state = try snapshot()
        guard let index = state.entries.firstIndex(where: { $0.id == Self.ownID }) else { throw RegistryError.notFound }
        var info = ownMetadata
        let result: Result<ProfileMetadata, ProfileError>
        do {
            let profile = try readOwn()
            result = .success(profile)
            info.creation = profile.creation
            info.expiration = profile.expiration
            state.entries[index].profileError = nil
        } catch {
            let issue = (error as? ProfileError) ?? .unreadable
            result = .failure(issue)
            if issue == .unreadable {
                info.creation = state.entries[index].metadata.creation
                info.expiration = state.entries[index].metadata.expiration
            }
            state.entries[index].profileError = issue
        }
        let old = state.entries[index]
        if old.metadata.bundleID != info.bundleID { state.entries[index].updates = nil }
        else if old.metadata.version != info.version, let binding = old.updates {
            state.entries[index].updates = UpdateBinding(source: binding.source)
        }
        state.entries[index].observeInstalled(info, error: state.entries[index].profileError, at: now)
        state.entries[index].metadata = info
        for i in state.entries.indices where all || i == index { state.entries[i].checkedAt = now }
        try save(state)
        return (state, result)
    }
}
