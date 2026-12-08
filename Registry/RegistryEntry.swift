import Foundation
import FriendStoreProfiles

public enum MetadataSource: String, Codable, Sendable {
    case installed, profile, ipa, manual

    public var title: String {
        switch self {
        case .installed: "Установленный FriendStore"
        case .profile: "Файл профиля"
        case .ipa: "Файл IPA"
        case .manual: "Введено вручную"
        }
    }
}

public enum RegistryStatus: String, Sendable {
    case valid = "Действует", expiring = "Истекает", expired = "Истёк", future = "Ещё не действует"
    case missing = "Нет профиля", unavailable = "Ошибка чтения"
}

public struct AppMetadata: Codable, Equatable, Sendable {
    public var name: String
    public var bundleID: String
    public var version: String
    public var source: MetadataSource
    public var creation: Date?
    public var expiration: Date?

    public init(name: String = "", bundleID: String = "", version: String = "", source: MetadataSource = .manual,
                creation: Date? = nil, expiration: Date? = nil) {
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.source = source
        self.creation = creation
        self.expiration = expiration
    }
}

public struct RegistryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public internal(set) var metadata: AppMetadata
    public internal(set) var delivery: DeliveryOperation?
    public internal(set) var ownUpdate: OwnUpdateObservation?
    public internal(set) var originalID: String?
    public internal(set) var mappedID: String?
    public internal(set) var localPackage: PackageReceipt?
    public internal(set) var providerRequest: ProviderRequest?
    public internal(set) var providerObservation: ProviderObservation?

    public var packageID: String { originalID ?? metadata.bundleID }
    public var installedID: String? { id == RegistryStore.ownID ? metadata.bundleID : mappedID }
    public var managed: Bool { metadata.source != .manual }
    public var observedExpiry: Date? { id == RegistryStore.ownID ? metadata.expiration : providerObservation?.expiration }
    public var referenceVersion: String {
        id == RegistryStore.ownID ? metadata.version : (providerObservation?.version ?? metadata.version)
    }
    public var availablePackage: PackageReceipt? {
        [localPackage, updates?.package].compactMap { $0 }.max { $0.verifiedAt < $1.verifiedAt }
    }
    public internal(set) var updates: UpdateBinding?
    public internal(set) var checkedAt: Date?
    public internal(set) var profileError: ProfileError?

    public func needsProfileUpdate(at now: Date) -> Bool {
        if id != RegistryStore.ownID, let observation = providerObservation {
            return observation.expiration.timeIntervalSince(now) <= 48 * 3600
        }
        let status = status(at: now)
        return status == .expiring || status == .expired
    }

    public func remaining(at now: Date) -> TimeInterval? {
        guard profileError == nil || observedExpiry != nil else { return nil }
        return (observedExpiry ?? metadata.expiration).map { max(0, $0.timeIntervalSince(now)) }
    }

    public func status(at now: Date) -> RegistryStatus {
        if let profileError, id == RegistryStore.ownID || observedExpiry == nil { return profileError == .missing ? .missing : .unavailable }
        guard let remaining = remaining(at: now) else { return .missing }
        if remaining == 0 { return .expired }
        if (id == RegistryStore.ownID || providerObservation == nil), let creation = metadata.creation, now < creation { return .future }
        return remaining <= 48 * 3600 ? .expiring : .valid
    }
}

public enum RegistryError: String, LocalizedError {
    case unmapped = "Укажите фактический Bundle ID из списка SideInstaller."
    case changed = "Запись или источник изменились во время операции."
    case damaged = "Нарушена структура сохранённого реестра."
    case invalid = "Проверьте название, Bundle ID и даты профиля."
    case duplicate = "Запись с таким Bundle ID уже существует."
    case own = "Сведения об установленном FriendStore обновляются автоматически."
    case notFound = "Запись уже удалена."
    case full = "Достигнут предел в 256 записей реестра."
    case archive = "Некорректный или неподдерживаемый архив IPA."
    case path = "В архиве обнаружен неоднозначный или небезопасный путь."
    case size = "Размер файла или число элементов превышает допустимый предел."
    case mismatch = "Bundle ID не соответствует идентификатору в профиле."
    case format = "Выберите файл .ipa или .mobileprovision."
    public var errorDescription: String? { rawValue }
}

public struct RegistrySnapshot: Codable, Sendable {
    public internal(set) var entries: [RegistryEntry]
    public internal(set) var thresholds: Set<Int>

    public var sortedEntries: [RegistryEntry] {
        entries.sorted {
            let left = $0.observedExpiry ?? $0.metadata.expiration ?? .distantFuture
            let right = $1.observedExpiry ?? $1.metadata.expiration ?? .distantFuture
            return left == right ? $0.metadata.bundleID < $1.metadata.bundleID : left < right
        }
    }
}
