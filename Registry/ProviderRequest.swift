import Foundation

public enum ProviderAction: String, Codable, Sendable, CaseIterable {
    case install, refresh, refreshAll
    public var shortcut: String {
        switch self {
        case .install: "FriendStore Install"
        case .refresh: "FriendStore Refresh"
        case .refreshAll: "FriendStore Refresh All"
        }
    }
}

public struct ProviderRequest: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case requested, fileSupplied, reported, openFailed }
    public let token: UUID
    public let action: ProviderAction
    public let created: Date
    public let targetID: String?
    public let package: PackageReceipt?
    public let previousExpiry: Date?
    public internal(set) var state: State

    public func accepts(_ token: UUID, at now: Date) -> Bool {
        self.token == token && [.requested, .fileSupplied].contains(state) &&
            (0..<86400).contains(now.timeIntervalSince(created))
    }
}

public struct ProviderObservation: Codable, Equatable, Sendable {
    public let bundleID: String
    public let version: String?
    public let expiration: Date
    public let received: Date
}

extension RegistryStore {
    public func mapInstalledID(_ id: UUID, value: String) throws {
        var state = try snapshot()
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let valid = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        guard id != Self.ownID, value.utf8.count <= 255, parts.count >= 2,
              parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(valid.contains) }),
              let index = state.entries.firstIndex(where: { $0.id == id && $0.managed }) else { throw RegistryError.invalid }
        guard !state.entries.contains(where: { $0.id != id && $0.installedID?.lowercased() == value.lowercased() }) else {
            throw RegistryError.duplicate
        }
        guard state.entries[index].mappedID != value else { return }
        state.entries[index].mappedID = value
        state.entries[index].providerRequest = nil
        state.entries[index].providerObservation = nil
        try save(state)
    }

    public func startProvider(_ action: ProviderAction, entryID: UUID?, selected: PackageReceipt? = nil, now: Date = .now) throws -> UUID {
        var state = try snapshot()
        let indices = state.entries.indices.filter { i in
            let row = state.entries[i]
            return row.managed && (action == .refreshAll ? row.installedID != nil : row.id == entryID)
        }
        guard !indices.isEmpty else { throw RegistryError.notFound }
        let token = UUID()
        for i in indices {
            let row = state.entries[i]
            let package = action == .install ? (selected ?? row.availablePackage) : nil
            if action == .install {
                guard let package, (row.localPackage == package || row.updates?.package == package),
                      package.metadata.bundleID == row.packageID else { throw RegistryError.mismatch }
            } else if row.installedID == nil { throw RegistryError.unmapped }
            state.entries[i].providerRequest = ProviderRequest(token: token, action: action, created: now,
                targetID: row.installedID, package: package, previousExpiry: row.observedExpiry, state: .requested)
        }
        try save(state)
        return token
    }

    public func pending(_ token: UUID, action: ProviderAction, now: Date = .now) throws -> RegistryEntry {
        guard let row = try snapshot().entries.first(where: {
            $0.providerRequest?.action == action && $0.providerRequest?.accepts(token, at: now) == true
        }) else { throw RegistryError.changed }
        return row
    }

    public func supplied(_ token: UUID, now: Date = .now) throws {
        var state = try snapshot()
        guard let i = state.entries.firstIndex(where: { $0.providerRequest?.accepts(token, at: now) == true }),
              let request = state.entries[i].providerRequest, request.action == .install, request.state == .requested, let package = request.package,
              state.entries[i].packageID == package.metadata.bundleID else { throw RegistryError.changed }
        state.entries[i].providerRequest?.state = .fileSupplied
        let row = state.entries[i]
        state.entries[i].delivery = DeliveryOperation(id: token, bundleID: row.installedID ?? row.packageID,
            version: package.metadata.version, sha256: package.sha256, previousVersion: row.metadata.version,
            phase: .awaitingInstallation, detail: "Проверенный IPA выдан команде. Результат установки ожидается.", changedAt: now)
        try save(state)
    }

    public func failedToOpen(_ token: UUID) throws {
        var state = try snapshot()
        for i in state.entries.indices where state.entries[i].providerRequest?.token == token &&
            state.entries[i].providerRequest?.state == .requested {
            state.entries[i].providerRequest?.state = .openFailed
        }
        try save(state)
    }

    public func recordProviderProfile(_ token: UUID, actualID: String, version: String?,
                                      expiration: Date, now: Date = .now) throws -> String {
        var state = try snapshot()
        guard let i = state.entries.firstIndex(where: { $0.installedID == actualID &&
            $0.providerRequest?.accepts(token, at: now) == true }), let request = state.entries[i].providerRequest,
              request.targetID == actualID, request.action != .install || request.state == .fileSupplied,
              (version ?? "").count <= 80, !(version ?? "").unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw RegistryError.changed }
        state.entries[i].providerObservation = ProviderObservation(bundleID: actualID, version: version,
                                                                   expiration: expiration, received: now)
        if state.entries[i].id != Self.ownID, var delivery = state.entries[i].delivery,
           delivery.phase == .awaitingInstallation, delivery.version == version,
           (delivery.bundleID == actualID || delivery.bundleID == state.entries[i].packageID),
           delivery.changedAt <= request.created || delivery.id == token {
            delivery.phase = .providerObserved
            delivery.detail = "Команда вернула версию \(delivery.version) для \(actualID). Запуск приложения проверяется на устройстве."
            delivery.changedAt = now
            state.entries[i].delivery = delivery
        }
        state.entries[i].providerRequest?.state = .reported
        try save(state)
        let comparison = request.previousExpiry.map { old in
            expiration > old ? "Дата стала позднее." : expiration == old ? "Дата не изменилась." : "Дата стала раньше."
        } ?? "Предыдущая дата неизвестна."
        return "«Команды» передали срок для \(actualID): \(expiration.formatted()). \(comparison)"
    }
}

extension ProviderRequest.State {
    public var title: String {
        switch self {
        case .requested: "Запрос подготовлен. Ожидается команда."
        case .fileSupplied: "IPA выдан команде. Результат установки ожидается."
        case .reported: "Получены сведения профиля из команды."
        case .openFailed: "Не удалось открыть «Команды»."
        }
    }
}
