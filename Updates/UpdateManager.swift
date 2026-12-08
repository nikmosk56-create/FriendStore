import Foundation
import FriendStoreKit
import FriendStoreModels
import FriendStorePackages
import FriendStoreRegistry
#if os(iOS)
import UserNotifications
#endif

public actor UpdateManager {
    public static let changed = Notification.Name("FriendStoreCore.updateActivity")
    #if os(iOS)
    public static let shared = UpdateManager(registry: .shared, journal: .shared, packages: .shared) { id, name, version in
        let center = UNUserNotificationCenter.current()
        let permission = await center.notificationSettings().authorizationStatus
        guard [.authorized, .provisional, .ephemeral].contains(permission) else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Доступно обновление"
        content.body = "\(name) · \(version)"
        try await center.add(UNNotificationRequest(identifier: "friendstore.update.\(id)", content: content, trigger: nil))
        return true
    }
    #endif
    private let registry: RegistryStore
    private let journal: OperationRunner
    private let packages: PackageManager
    private let transport: any HTTPSFetching
    private let notify: @Sendable (UUID, String, String) async throws -> Bool
    private var checking = Set<UUID>()
    private var downloading: [UUID: Task<PackageReceipt, Error>] = [:]
    private var batch = false

    init(registry: RegistryStore, journal: OperationRunner, packages: PackageManager,
         transport: any HTTPSFetching = HTTPSClient(),
         notify: @escaping @Sendable (UUID, String, String) async throws -> Bool) {
        self.registry = registry
        self.journal = journal
        self.packages = packages
        self.transport = transport
        self.notify = notify
    }

    public func importFile(_ url: URL) async throws -> UUID {
        try await journal.check(.packageDownload, source: .application) {
            let package = try await self.packages.importIPA(url)
            let id = try await self.registry.remember(package)
            return (id, StageResult(.success, "Проверен локальный IPA \(package.metadata.bundleID), SHA-256 \(package.sha256)."))
        }
    }

    public func preview(_ source: UpdateSource, bundleID: String) async throws -> AppRelease {
        try await ReleaseCatalog.latest(source, bundleID: bundleID, transport: transport)
    }

    public func acquire(_ release: AppRelease, from source: UpdateSource, bundleID: String) async throws -> UUID {
        try await journal.check(.packageDownload, source: .application) {
            let package = try await self.packages.obtain(release, bundleID: bundleID)
            let id = try await self.registry.remember(package)
            try await self.registry.bind(id, to: source)
            return (id, StageResult(.success, "Пакет \(package.metadata.bundleID) версии \(package.metadata.version) проверен."))
        }
    }

    public func isDownloading(_ id: UUID) -> Bool { downloading[id] != nil }
    public func cancel(_ id: UUID) { downloading[id]?.cancel() }

    private func entry(_ id: UUID) async throws -> RegistryEntry {
        guard let row = try await registry.snapshot().entries.first(where: { $0.id == id }) else { throw RegistryError.notFound }
        return row
    }

    public func configure(_ id: UUID, source: UpdateSource?) async throws {
        if let source { _ = try ReleaseCatalog.endpoint(source) }
        try await registry.bind(id, to: source)
    }

    public static func newer(_ release: AppRelease, than local: String) -> Bool? {
        guard let current = AppVersion(local), let remote = AppVersion(release.version) else { return nil }
        return remote > current
    }

    @discardableResult
    public func check(_ id: UUID, source: LaunchSource, timeout: TimeInterval = 12) async throws -> Bool {
        guard checking.insert(id).inserted else { throw UpdateError.busy }
        defer { checking.remove(id) }
        guard downloading[id] == nil else { throw UpdateError.busy }
        return try await journal.check(.updateCheck, source: source, entryID: id) {
            let row = try await self.entry(id)
            guard var binding = row.updates else { throw UpdateError.unbound }
            let release: AppRelease
            do {
                release = try await ReleaseCatalog.latest(binding.source, bundleID: row.packageID,
                                                          transport: self.transport, timeout: timeout)
            } catch {
                try Task.checkCancellation()
                binding.checkedAt = Date()
                binding.lastError = error.localizedDescription
                try await self.registry.commit(binding, for: id)
                throw error
            }
            try Task.checkCancellation()
            let newer = Self.newer(release, than: row.referenceVersion)
            binding.checkedAt = Date()
            binding.lastError = nil
            binding.release = release
            try await self.registry.commit(binding, for: id)
            if newer == true, binding.notifiedVersion != release.version,
               try await self.notify(id, row.metadata.name, release.version) {
                binding.notifiedVersion = release.version
                try await self.registry.commit(binding, for: id)
            }
            let detail: String
            switch newer {
            case true: detail = "Доступна версия \(release.version)."
            case false: detail = "Более новой версии нет."
            default: detail = "В источнике версия \(release.version). Версия в реестре неизвестна или имеет другой формат."
            }
            return (newer == true, StageResult(.success, detail))
        }
    }

    public func checkAll(source: LaunchSource) async throws -> String {
        guard !batch else { throw UpdateError.busy }
        batch = true
        defer { batch = false }
        return try await journal.check(.updateCheck, source: source) {
            let entries = try await self.registry.snapshot().entries.filter { $0.managed && $0.updates != nil }.sorted {
                ($0.updates?.checkedAt ?? .distantPast, $0.id.uuidString) < ($1.updates?.checkedAt ?? .distantPast, $1.id.uuidString)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(22))
            var found = 0, errors = 0, processed = 0
            for row in entries {
                try Task.checkCancellation()
                let seconds = ContinuousClock.now.duration(to: deadline).components.seconds
                guard seconds >= 1 else { break }
                do {
                    if try await self.check(row.id, source: source, timeout: min(12, Double(seconds))) { found += 1 }
                } catch is CancellationError { throw CancellationError() }
                catch { errors += 1 }
                processed += 1
            }
            let summary = entries.isEmpty ? "Источники обновлений ещё не добавлены." :
                "Проверено: \(processed) из \(entries.count). Доступны обновления: \(found). Ошибки: \(errors). Отложено: \(entries.count - processed)."
            return (summary, StageResult(errors > 0 ? .failure : processed < entries.count ? .timedOut : .success, summary))
        }
    }

    /// The caller supplies the exact release shown in the consent dialog.
    public func download(_ id: UUID, confirmed release: AppRelease) async throws -> PackageReceipt {
        guard downloading[id] == nil, !checking.contains(id) else { throw UpdateError.busy }
        guard downloading.count < 2 else { throw UpdateError.capacity }
        let task = Task {
            try await journal.check(.packageDownload, source: .application, entryID: id) {
                let row = try await self.entry(id)
                guard var binding = row.updates, binding.release == release,
                      UpdateStep.canPrepare(release, for: row, at: .now) else { throw UpdateError.stale }
                let package = try await self.packages.obtain(release, bundleID: row.packageID)
                try Task.checkCancellation()
                binding.package = package
                try await self.registry.commit(binding, for: id)
                return (package, StageResult(.success, "IPA \(package.metadata.version) проверен и помещён в кэш."))
            }
        }
        downloading[id] = task
        NotificationCenter.default.post(name: Self.changed, object: nil)
        defer {
            downloading[id] = nil
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}
