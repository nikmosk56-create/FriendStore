import Foundation
import FriendStoreProfiles

public enum DeliveryPhase: String, Codable, Sendable {
    case packageVerified, awaitingSignature, handedOff, awaitingInstallation, providerObserved, installationConfirmed, failed

    public var title: String {
        switch self {
        case .packageVerified: "Пакет проверен"
        case .awaitingSignature: "Ожидается подпись"
        case .handedOff: "Передан внешнему инструменту"
        case .awaitingInstallation: "Ожидается установка"
        case .providerObserved: "Команда сообщила ожидаемую версию"
        case .installationConfirmed: "Установка подтверждена"
        case .failed: "Операция завершилась ошибкой"
        }
    }
}

public struct DeliveryOperation: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let bundleID: String
    public let version: String
    public let sha256: String
    public let previousVersion: String
    public internal(set) var phase: DeliveryPhase
    public internal(set) var detail: String
    public internal(set) var changedAt: Date
}

public struct OwnUpdateObservation: Codable, Equatable, Sendable {
    public let previousVersion: String
    public let version: String
    public internal(set) var previousExpiration: Date?
    public let observedAt: Date
    public let creation: Date?
    public let expiration: Date?
    public let profileError: ProfileError?

    public var expirationChange: String {
        guard let previousExpiration, let expiration else { return "Для сравнения нужны обе даты окончания." }
        if previousExpiration == expiration { return "Дата окончания не изменилась." }
        let verb = expiration > previousExpiration ? "Срок увеличился" : "Срок сократился"
        return "\(verb): \(previousExpiration.formatted()) → \(expiration.formatted())."
    }

    public var summary: String {
        let versions = previousVersion == version ? "Изменился профиль версии \(version)." : "Версия \(previousVersion) → \(version)."
        if let creation, let expiration {
            return "\(versions) Встроенный профиль: \(creation.formatted()) — \(expiration.formatted())."
        }
        return versions + " " + (profileError?.localizedDescription ?? "Даты профиля недоступны.")
    }
}

extension RegistryEntry {
    mutating func observeInstalled(_ actual: AppMetadata, error: ProfileError?, at now: Date) {
        guard metadata.bundleID == actual.bundleID else {
            ownUpdate = nil
            delivery = nil
            return
        }
        let versionChanged = metadata.version != actual.version
        let datesChanged = metadata.creation != actual.creation || metadata.expiration != actual.expiration
        let recoveredDates = ownUpdate?.version == actual.version && ownUpdate?.profileError != nil
        if versionChanged || (checkedAt != nil && error == nil && (datesChanged || recoveredDates)) {
            let previous = recoveredDates && !versionChanged ? ownUpdate?.previousVersion : nil
            let oldExpiry = recoveredDates && !versionChanged ? ownUpdate?.previousExpiration : metadata.expiration
            ownUpdate = OwnUpdateObservation(previousVersion: previous ?? metadata.version, version: actual.version,
                                             previousExpiration: oldExpiry, observedAt: now, creation: error == nil ? actual.creation : nil,
                                             expiration: error == nil ? actual.expiration : nil, profileError: error)
        }
        if var operation = delivery, [.handedOff, .awaitingInstallation].contains(operation.phase),
           versionChanged, operation.bundleID == actual.bundleID, operation.version == actual.version,
           operation.previousVersion != actual.version {
            operation.phase = .installationConfirmed
            operation.detail = "Запущен FriendStore \(actual.version). Канал установки и подпись IPA по этому наблюдению не определяются."
            operation.changedAt = now
            delivery = operation
        }
    }
}
